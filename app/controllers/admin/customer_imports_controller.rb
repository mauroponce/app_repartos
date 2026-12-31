module Admin
  class CustomerImportsController < BaseController
    before_action :require_super_admin_support!
    before_action :block_new_water_imports, only: %i[new create template update_row commit]
    before_action :set_import, only: %i[show commit update_row]

    def index
      @imports = current_company.customer_imports.includes(:uploaded_by).order(created_at: :desc)
    end

    def template
      return head :not_found unless current_company.water_delivery?

      send_file Rails.root.join("app/assets/templates/plantilla_importacion_agua.xlsx"),
        filename: "plantilla_importacion_agua.xlsx",
        type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        disposition: "attachment"
    end

    def new
      @import = current_company.customer_imports.new
    end

    def create
      file = params.dig(:customer_import, :source_file)
      if file.blank?
        redirect_to new_admin_customer_import_path, alert: "Seleccioná un archivo para importar."
        return
      end

      original_filename = file.respond_to?(:original_filename) ? file.original_filename.to_s : ""
      allowed_extensions = current_company.water_delivery? ? %w[.xlsx .csv] : %w[.xlsx]
      unless allowed_extensions.any? { |ext| original_filename.downcase.end_with?(ext) } && file.size <= 5.megabytes
        redirect_to new_admin_customer_import_path, alert: "Formato o tamaño no válido. Subí un XLSX#{' o CSV' if current_company.water_delivery?} de hasta 5 MB."
        return
      end

      source_io = file.respond_to?(:tempfile) ? file.tempfile : file
      parsed_rows = Imports::ParseSpreadsheet.new(io: source_io, filename: original_filename).call
      if parsed_rows.empty?
        redirect_to new_admin_customer_import_path, alert: "El archivo no contiene filas válidas."
        return
      end

      source_io.rewind if source_io.respond_to?(:rewind)
      file.rewind if file.respond_to?(:rewind)

      ActiveRecord::Base.transaction do
        @import = current_company.customer_imports.create!(
          uploaded_by: current_user,
          status: "pending",
          total_rows: parsed_rows.size,
          processed_rows: 0,
          unlocated_count: parsed_rows.size
        )
        @import.source_file.attach(file)

        parsed_rows.each do |entry|
          ext = entry[:extracted] || {}
          water_values, water_error = Imports::WaterQuantities.parse(ext, enabled: current_company.water_enabled?)
          opening_values, opening_error = Imports::WaterOpeningAmounts.parse(ext, enabled: current_company.water_delivery?)
          if current_company.water_delivery?
            disabled = [ 20, 12 ].select { |size| !current_company.water_sizes.include?(size) && water_values["water_usual_#{size}l".to_sym].to_i.positive? }
            water_error = [ water_error, "El consumo habitual usa formatos deshabilitados: #{disabled.join(', ')} L." ].compact.join(" ").presence if disabled.any?
          end
          @import.rows.create!(
            company: current_company,
            row_number: entry[:row_number],
            raw_data: entry[:raw_data].merge("_water_import_error" => [ water_error, opening_error ].compact.join(" ").presence).compact,
            normalized_name: ext[:name],
            normalized_external_code: ext[:external_code],
            normalized_phone: ext[:phone],
            normalized_street: ext[:street],
            normalized_street_number: ext[:street_number],
            normalized_address_details: ext[:address_details],
            **water_values,
            **opening_values,
            location_status: "unlocated"
          )
        end
      end

      CustomerImportProcessJob.perform_later(@import.id)

      redirect_to admin_customer_import_path(@import),
        notice: "Archivo cargado (#{@import.total_rows} filas). Procesando normalización y geocodificación en vivo."
    rescue Zip::Error, Roo::Error, ArgumentError => e
      redirect_to new_admin_customer_import_path, alert: "No se pudo leer el archivo: #{e.message}"
    end

    def show
      @status_filter = params[:location_status].to_s.strip
      @rows = @import.rows.includes(:locality).ordered
      @rows = @rows.where(location_status: @status_filter) if Customer::LOCATION_STATUSES.include?(@status_filter)
      @localities_by_province = current_company.service_localities.group_by(&:province_name)
                                .transform_values { |locs| locs.map { |l| [ l.label, l.id ] } }
      @map_center = current_company.map_center_coordinates
    end

    def update_row
      if current_company.water_delivery? && @import.status != "ready_for_review"
        redirect_to admin_customer_import_path(@import), alert: "Esperá a que termine el análisis o creá una nueva importación para corregir datos ya confirmados."
        return
      end
      row = @import.rows.find(params[:row_id])
      attrs = params.require(:customer_import_row).permit(
        :normalized_name, :normalized_external_code, :customer_id, :normalized_street, :normalized_street_number, :normalized_address_details,
        :locality_id, :latitude, :longitude, :excluded,
        *(current_company.water_enabled? ? [ :water_initial_20l, :water_initial_12l, :water_usual_20l, :water_usual_12l ] : []),
        *(current_company.water_delivery? ? [ :water_opening_debt, :water_opening_credit ] : [])
      )

      if attrs.key?(:locality_id) && attrs[:locality_id].present? && !current_company.service_localities.exists?(id: attrs[:locality_id])
        attrs.delete(:locality_id) # solo localidades del catálogo de la empresa
      end
      if attrs[:customer_id].present? && !current_company.customers.exists?(id: attrs[:customer_id])
        redirect_to admin_customer_import_path(@import), alert: "El cliente elegido no pertenece a esta empresa."
        return
      end

      address_changed = (attrs.key?(:normalized_street) && attrs[:normalized_street].to_s != row.normalized_street.to_s) ||
                        (attrs.key?(:normalized_street_number) && attrs[:normalized_street_number].to_s != row.normalized_street_number.to_s) ||
                        (attrs.key?(:locality_id) && attrs[:locality_id].to_s != row.locality_id.to_s)
      coords_changed = (attrs.key?(:latitude) && attrs[:latitude].to_s != row.latitude.to_s) ||
                       (attrs.key?(:longitude) && attrs[:longitude].to_s != row.longitude.to_s)

      row.assign_attributes(attrs)
      verified = Geocoding::LocationToken.read(params[:geocoded_location_token],
        street: row.normalized_street, street_number: row.normalized_street_number,
        locality_id: row.locality_id, company_id: current_company.id) if params[:geocoded_location_token].present?
      if row.raw_data["_water_import_error"].present? && params[:confirm_water_opening_correction] == "1"
        row.raw_data = row.raw_data.except("_water_import_error")
      end
      if address_changed && !coords_changed && !verified
        row.assign_attributes(latitude: nil, longitude: nil, location_status: "unlocated", manually_confirmed: false)
      end
      confirm_flag = ActiveModel::Type::Boolean.new.cast(params[:confirm_location])
      if verified && !confirm_flag
        row.assign_attributes(latitude: verified[:latitude], longitude: verified[:longitude],
          location_status: verified[:status], manually_confirmed: false)
        row.geocode_notes = verified[:status] == "confirmed" ? "Dirección encontrada automáticamente" : "Ubicación aproximada"
      elsif row.latitude.present? && row.longitude.present? && (confirm_flag || coords_changed)
        row.location_status = "confirmed"
        row.manually_confirmed = true
        row.geocode_notes = "Confirmado manualmente en revisión"
      end
      row.save!
      @import.recalculate_counters!

      redirect_to admin_customer_import_path(@import, location_status: params[:location_status].presence),
        notice: "Fila ##{row.row_number} actualizada."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to admin_customer_import_path(@import), alert: e.record.errors.full_messages.to_sentence
    end

    def commit
      unless @import.status == "ready_for_review"
        redirect_to admin_customer_import_path(@import), alert: "La importación todavía no está lista para confirmar."
        return
      end

      if @import.rows.included_rows.any? { |row| row.raw_data["_water_import_error"].present? }
        redirect_to admin_customer_import_path(@import), alert: "Corregí o excluí las filas con saldos iniciales inválidos."
        return
      end

      result = Imports::CommitImport.new(@import).call
      notice = "Importación completada: #{result.created_count} creados, #{result.updated_count} actualizados"
      notice += ", #{result.protected_locations_count} ubicaciones manuales protegidas" if result.protected_locations_count.positive?
      notice += ", #{result.skipped_count} omitidos por datos incompletos" if result.skipped_count.positive?

      redirect_to admin_customers_path, notice: notice
    rescue StandardError => e
      redirect_to admin_customer_import_path(@import), alert: "No se pudo confirmar la importación: #{e.message}"
    end

    private

    def require_super_admin_support!
      head :not_found unless impersonator_session
    end

    def block_new_water_imports
      return unless current_company.water_delivery?

      redirect_to admin_customer_imports_path, alert: "Las importaciones anteriores de agua son de solo consulta; las nuevas se realizan desde Super Admin."
    end

    def set_import
      @import = current_company.customer_imports.find(params[:id])
    end
  end
end
