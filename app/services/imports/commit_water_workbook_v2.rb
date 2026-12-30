module Imports
  class CommitWaterWorkbookV2
    class InvalidApproval < StandardError; end
    class InvalidImport < StandardError; end

    def initialize(company:, parsed:, actor:, import_key:, approval_reference:)
      @company, @parsed, @actor = company, parsed, actor
      @import_key, @approval_reference = import_key.to_s, approval_reference
    end

    def call
      ApproveWaterWorkbookV2.authorize!(@company, @actor)
      raise InvalidImport, "Indicá un identificador de importación válido." if @import_key.blank? || @import_key.length > 255
      raise InvalidApproval, "Falta la referencia de revisión aprobada." unless @approval_reference.is_a?(String)
      payload = Rails.application.message_verifier(:water_workbook_v2_review).verified(@approval_reference)
      payload = payload.with_indifferent_access if payload.is_a?(Hash)
      unless payload.is_a?(Hash) && payload[:company_id] == @company.id && payload[:actor_id] == @actor.id &&
          payload[:content_digest] == ApproveWaterWorkbookV2.digest(@parsed.to_h)
        raise InvalidApproval, "La aprobación no corresponde a la empresa, operador o datos; revisá nuevamente el archivo."
      end
      date = Date.iso8601(payload.fetch(:reference_date))
      batch = @company.with_lock(requires_new: true) do
        @actor = User.lock.find(@actor.id)
        ApproveWaterWorkbookV2.authorize!(@company, @actor)
        if (previous = WaterWorkbookV2Import.find_by(company: @company, import_key: @import_key))
          raise InvalidImport, "El identificador ya se usó con otros datos." unless previous.content_digest == payload[:content_digest] && previous.review_digest == payload[:review_digest] &&
            previous.reference_date == date && previous.actor_id == @actor.id
          return previous
        end
        lock_affected_records!
        preview = ReviewWaterWorkbookV2.new(company: @company, parsed: @parsed, reference_date: date).call
        unless preview.valid? && ApproveWaterWorkbookV2.digest(preview.rows) == payload[:review_digest]
          raise InvalidApproval, "La información cambió desde la revisión; revisá nuevamente el archivo."
        end
        @batch = WaterWorkbookV2Import.create!(company: @company, actor: @actor, import_key: @import_key,
          content_digest: payload[:content_digest], review_digest: payload[:review_digest], reference_date: date,
          confirmed_at: Time.current, summary: summary(preview))
        save_container_types(preview)
        save_products(preview)
        save_customers(preview)
        save_consumptions(preview)
        save_monetary_openings(preview)
        save_container_openings(preview)
        save_routes(preview)
        @batch
      end
      today = Time.current.in_time_zone(@company.time_zone).to_date
      ActiveRecord.after_all_transactions_commit do
        PrepareDeliveryDayJob.perform_later(@company.id, today.iso8601)
      end
      batch
    rescue Date::Error, KeyError
      raise InvalidApproval, "La referencia de revisión no es válida."
    end

    private

    def lock_affected_records!
      # FOR UPDATE protege también las inserciones con claves foráneas a los clientes.
      [ @company.users, @company.returnable_container_types, @company.products, @company.customers ].each do |scope|
        scope.order(:id).lock.load
      end
      [ CustomerProduct, CustomerContainerBalance, CustomerSchedule, WaterAccountEntry, WaterContainerMovement,
        WaterWorkbookV2Opening ].each { |model| model.where(company_id: @company.id).order(:id).lock.load }
    end

    def summary(preview)
      preview.rows.group_by { |item| item[:action] }.transform_values(&:size).merge(
        "clients_created" => preview.clients.count { |row| row[:action] == :create },
        "clients_updated" => preview.clients.count { |row| row[:action] == :update },
        "products" => preview.products.size,
        "routes" => preview.routes.count { |row| %i[create update].include?(row[:action]) },
        "monetary_openings" => preview.monetary_openings.count { |row| row[:action] == :create },
        "container_openings" => preview.container_openings.count { |row| row[:action] == :create },
        "verified_monetary_openings" => preview.monetary_openings.count { |row| row[:effective][:known] },
        "verified_container_openings" => preview.container_openings.count { |row| row[:effective][:known] })
    end

    def save_container_types(preview)
      @containers = {}
      preview.container_types.each do |item|
        record = item[:record_id] ? @company.returnable_container_types.find(item[:record_id]) : @company.returnable_container_types.new
        record.assign_attributes(item[:effective].slice(:external_code, :name, :historical_key))
        record.save! if record.new_record? || record.has_changes_to_save?
        @containers[item[:proposed][:external_code]] = record
      end
    end

    def save_products(preview)
      @products = {}
      preview.products.each do |item|
        record = item[:record_id] ? @company.products.find(item[:record_id]) : @company.products.new
        record.assign_attributes(item[:effective].slice(:external_code, :name, :sale_unit, :price, :active, :historical_key, :containers_per_unit))
        record.returnable_container_type = @containers.fetch(item[:references][:container_code]) if item[:references][:container_code]
        record.save! if record.new_record? || record.has_changes_to_save?
        @products[item[:proposed][:external_code]] = record
      end
    end

    def save_customers(preview)
      @customers = {}
      preview.clients.each do |item|
        record = item[:record_id] ? @company.customers.find(item[:record_id]) : @company.customers.new
        record.assign_attributes(item[:effective].slice(:external_code, :name, :phone, :street, :street_number, :locality_id, :address_details, :notes))
        record.save! if record.new_record? || record.has_changes_to_save?
        @customers[item[:proposed][:external_code]] = record
        WaterImportLocation.create!(company: @company, water_workbook_v2_import: @batch, customer: record,
          address_snapshot: WaterImportLocation.address_for(record), status: record.location_status == "confirmed" ? "protected" : "pending")
      end
    end

    def save_consumptions(preview)
      preview.consumptions.each do |item|
        next if item[:action] == :unchanged
        customer = @customers.fetch(item[:references][:customer_code])
        product = @products.fetch(item[:references][:product_code])
        quantity = item[:effective][:usual_quantity]
        if product.historical_key.present? && !quantity.nil?
          customer.update!("water_usual_#{product.historical_key.delete_prefix('water_')}" => quantity)
        end
        record = customer.customer_products.find_or_initialize_by(company: @company, product: product)
        record.assign_attributes(item[:effective].slice(:usual_quantity))
        record.save!
      end
    end

    def save_monetary_openings(preview)
      preview.monetary_openings.each do |item|
        next unless item[:action] == :create
        customer = @customers.fetch(item[:references][:customer_code])
        amount = item[:effective][:amount]
        customer.water_account_entries.create!(company: @company, actor: domain_actor, kind: "opening", amount: amount,
          reason: "Apertura importación V2 ##{@batch.id}") unless amount.zero?
        customer.update!(water_account_opening_known: true)
        WaterWorkbookV2Opening.create!(company: @company, customer: customer, water_workbook_v2_import: @batch, kind: "account", amount: amount)
      end
    end

    def save_container_openings(preview)
      preview.container_openings.each do |item|
        next unless item[:action] == :create
        customer = @customers.fetch(item[:references][:customer_code])
        type = @containers.fetch(item[:references][:container_code])
        quantity = item[:effective][:quantity]
        balance = customer.customer_container_balances.find_by(returnable_container_type_id: type.id)
        unless balance
          balance = customer.customer_container_balances.new(company: @company, returnable_container_type: type,
            quantity: 0, opening_known: false)
          balance.ledger_write = true
          balance.save!
        end
        before = balance.quantity
        balance.ledger_write = true
        balance.update!(quantity: quantity, opening_known: true)
        customer.water_container_movements.create!(company: @company, returnable_container_type: type,
          size_liters: type.historical_key&.delete_prefix("water_")&.delete_suffix("l")&.to_i,
          actor: domain_actor, kind: "initial", delta: quantity - before, balance_before: before,
          balance_after: quantity, reason: "Cantidad inicial de importación V2 ##{@batch.id}")
        WaterWorkbookV2Opening.create!(company: @company, customer: customer, water_workbook_v2_import: @batch,
          returnable_container_type: type, kind: "container", quantity: quantity)
      end
    end

    def save_routes(preview)
      preview.routes.each do |item|
        next if item[:action] == :unchanged
        customer = @customers.fetch(item[:references][:customer_code])
        record = item[:record_id] ? customer.customer_schedules.find(item[:record_id]) : customer.customer_schedules.new(company: @company)
        attributes = item[:effective].slice(:weekday, :usual_driver_id, :interval_weeks, :starts_on, :ends_on,
          :usual_order, :time_window_mode, :preferred_time, :window_start, :window_end)
        attributes.delete(:usual_driver_id) if record.persisted? && item[:proposed][:usual_driver_id].nil?
        record.assign_attributes(attributes)
        record.save!
      end
    end

    def domain_actor
      @actor.super_admin? ? nil : @actor
    end
  end
end
