module Admin
  class CustomerImportsController < BaseController
    before_action :set_import, only: %i[show commit update_row]

    def index
      @imports = current_company.customer_imports.includes(:uploaded_by).order(created_at: :desc)
    end

    def new
      @import = current_company.customer_imports.new
    end

    def create
      file = params.dig(:customer_import, :source_file)
      if file.blank?
        redirect_to new_admin_customer_import_path, alert: "Seleccioná un archivo CSV o XLSX."
        return
      end

      @import = current_company.customer_imports.create!(
        uploaded_by: current_user,
        status: "pending"
      )
      @import.source_file.attach(file)
      Imports::ProcessImportJob.perform_later(@import.id)

      redirect_to admin_customer_import_path(@import),
        notice: "Importación encolada. Gemini normalizará las direcciones y LocationIQ las geocodificará en segundo plano."
    end

    def show
      @status_filter = params[:location_status].to_s.strip
      @rows = @import.rows.includes(:locality).ordered
      @rows = @rows.where(location_status: @status_filter) if Customer::LOCATION_STATUSES.include?(@status_filter)
      @localities_by_province = current_company.service_localities.group_by(&:province_name)
                                .transform_values { |locs| locs.map { |l| [ l.label, l.id ] } }
    end

    def update_row
      row = @import.rows.find(params[:row_id])
      attrs = params.require(:customer_import_row).permit(
        :normalized_name, :normalized_street, :normalized_street_number,
        :locality_id, :latitude, :longitude, :excluded
      )

      if attrs[:locality_id].present? && !current_company.service_localities.exists?(id: attrs[:locality_id])
        attrs.delete(:locality_id) # solo localidades del catálogo de la empresa
      end

      row.assign_attributes(attrs)
      if row.latitude.present? && row.longitude.present? && ActiveModel::Type::Boolean.new.cast(params[:confirm_location])
        row.location_status = "confirmed"
        row.manually_confirmed = true
        row.geocode_notes = "Confirmado manualmente en revisión"
      end
      row.save!
      @import.recalculate_counters!

      redirect_to admin_customer_import_path(@import, location_status: params[:location_status]),
        notice: "Fila ##{row.row_number} actualizada."
    end

    def commit
      unless @import.status == "ready_for_review"
        redirect_to admin_customer_import_path(@import), alert: "La importación todavía no está lista para confirmar."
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

    def set_import
      @import = current_company.customer_imports.find(params[:id])
    end
  end
end
