module Imports
  class CommitImport
    class InvalidStatusError < StandardError; end

    Result = Struct.new(:created_count, :updated_count, :skipped_count, :protected_locations_count, keyword_init: true)

    def initialize(customer_import)
      @import = customer_import
      @company = customer_import.company
    end

    def call
      created = 0
      updated = 0
      skipped = 0
      protected_locations = 0

      @import.with_lock do
        unless @import.status == "ready_for_review"
          raise InvalidStatusError, "La importación ya fue confirmada o no está lista para confirmar."
        end

        @import.update!(status: "committing")
        load_existing_customers!

        @import.rows.included_rows.includes(:locality).ordered.each do |row|
          if row.normalized_name.blank? || row.normalized_street.blank? || row.locality.blank?
            skipped += 1
            next
          end

          row_notes = row.raw_data&.dig("notes").presence || row.raw_data&.dig("notas").presence
          customer = find_existing_customer(row)

          if customer
            customer.assign_attributes(
              name: row.normalized_name,
              code: assignable_code(row.normalized_code, existing: customer),
              phone: row.normalized_phone.presence || customer.phone,
              street: row.normalized_street,
              street_number: row.normalized_street_number.presence || customer.street_number,
              address_details: row.normalized_address_details.presence || customer.address_details,
              locality: row.locality,
              notes: customer.notes.presence || row_notes
            )
            address_changed = customer.street_changed? || customer.locality_id_changed?
            customer.save!
            index_customer(customer)

            if customer.location_manually_confirmed?
              protected_locations += 1
            elsif row.latitude.present? && row.longitude.present?
              customer.apply_location!(
                latitude: row.latitude,
                longitude: row.longitude,
                status: row.location_status,
                manual: row.manually_confirmed?
              )
            elsif address_changed
              customer.apply_location!(
                latitude: nil,
                longitude: nil,
                status: "unlocated",
                manual: false
              )
            end
            updated += 1
          else
            customer = @company.customers.create!(
              name: row.normalized_name,
              code: assignable_code(row.normalized_code),
              phone: row.normalized_phone.presence,
              street: row.normalized_street,
              street_number: row.normalized_street_number.presence,
              address_details: row.normalized_address_details.presence,
              locality: row.locality,
              notes: row_notes,
              latitude: row.latitude,
              longitude: row.longitude,
              location_status: row.latitude.present? ? row.location_status : "unlocated",
              location_manually_confirmed: row.manually_confirmed? && row.latitude.present?,
              location_confirmed_at: (row.location_status == "confirmed" && row.latitude.present?) ? Time.current : nil
            )
            index_customer(customer)
            created += 1
          end

          row.update!(customer: customer)
        end

        @import.update!(status: "completed", completed_at: Time.current)
      end

      Result.new(
        created_count: created,
        updated_count: updated,
        skipped_count: skipped,
        protected_locations_count: protected_locations
      )
    rescue InvalidStatusError
      raise
    rescue StandardError => e
      @import.update!(status: "ready_for_review", error_message: e.message)
      raise
    end

    private

    def load_existing_customers!
      @customers_by_code = {}
      @customers_by_identity = {}

      @company.customers.find_each do |customer|
        index_customer(customer)
      end
    end

    def index_customer(customer)
      @customers_by_code[customer.code] = customer if customer.code.present?
      return if customer.locality_id.blank? || customer.name.blank? || customer.street.blank?

      @customers_by_identity[identity_key(customer.locality_id, customer.name, customer.street)] ||= customer
    end

    def identity_key(locality_id, name, street)
      [ locality_id, name.to_s.downcase.strip, street.to_s.downcase.strip ]
    end

    def assignable_code(raw_code, existing: nil)
      code = raw_code.to_s.strip.presence
      return existing&.code if code.blank?

      taken_by = @customers_by_code[code]
      if taken_by.nil? || taken_by == existing
        code
      else
        existing&.code
      end
    end

    def find_existing_customer(row)
      if row.normalized_code.present?
        found = @customers_by_code[row.normalized_code]
        return found if found
      end

      @customers_by_identity[identity_key(row.locality_id, row.normalized_name, row.normalized_street)]
    end
  end
end
