module SuperAdmin
  class WaterImportLocationsController < BaseController
    before_action :reject_impersonation
    before_action :set_import
    before_action { response.headers["Cache-Control"] = "no-store" }

    def show
      @entries = @import.water_import_locations.includes(customer: :locality).order(Arel.sql("CASE status WHEN 'review' THEN 0 WHEN 'not_found' THEN 1 WHEN 'error' THEN 2 WHEN 'stale' THEN 3 WHEN 'exact' THEN 4 ELSE 5 END"), :id)
      @counts = @import.water_import_locations.group(:status).count
      @localities = Locality.where(id: @entries.map { |entry| entry.address_snapshot["locality_id"] }.compact.uniq).index_by(&:id)
    end

    def search
      @import.water_import_locations.where(status: %w[error stale]).includes(:customer).find_each do |entry|
        customer = entry.customer
        customer.with_lock do
          if customer.location_status == "confirmed" || customer.location_manually_confirmed?
            entry.update!(status: "protected")
          else
            entry.update!(status: "pending", address_snapshot: WaterImportLocation.address_for(customer), found_address: nil, latitude: nil, longitude: nil)
          end
        end
      end
      WaterImportGeocodingJob.perform_later(@import.id)
      redirect_to super_admin_company_water_import_location_path(@company, @import), notice: "Búsqueda encolada. Podés volver a esta página para ver el avance."
    end

    def confirm
      ids = Array(params[:location_ids]).map(&:to_s)
      if ids.empty? || ids.size > 3000 || ids.any? { |id| !id.match?(/\A\d+\z/) } || ids.uniq.size != ids.size
        return redirect_to super_admin_company_water_import_location_path(@company, @import), alert: "Seleccioná ubicaciones exactas para confirmar."
      end
      WaterImportLocation.transaction do
        entries = @import.water_import_locations.where(id: ids).order(:id).lock.to_a
        raise ArgumentError unless entries.size == ids.size
        entries.each do |entry|
          customer = @company.customers.lock.find(entry.customer_id)
          unless entry.status == "exact" && entry.latitude.present? && entry.longitude.present? &&
              !customer.location_manually_confirmed? && customer.location_status != "confirmed" &&
              WaterImportLocation.address_for(customer) == entry.address_snapshot
            raise ArgumentError
          end
          customer.apply_location!(latitude: entry.latitude, longitude: entry.longitude, status: "confirmed", manual: true)
          entry.update!(status: "confirmed", confirmed_by: current_user, confirmed_at: Time.current)
        end
      end
      redirect_to super_admin_company_water_import_location_path(@company, @import), notice: "Ubicaciones confirmadas."
    rescue ArgumentError
      redirect_to super_admin_company_water_import_location_path(@company, @import), alert: "Alguna ubicación cambió o ya no es elegible. Revisá nuevamente la selección."
    end

    def confirm_manual
      entry = @import.water_import_locations.find(params[:location_id])
      latitude = Float(params[:latitude])
      longitude = Float(params[:longitude])
      raise ArgumentError unless latitude.finite? && longitude.finite? && latitude.between?(-90, 90) && longitude.between?(-180, 180) && params[:confirm_location] == "1"

      entry.with_lock do
        customer = @company.customers.lock.find(entry.customer_id)
        raise ArgumentError unless %w[review not_found exact].include?(entry.status) && customer.location_status != "confirmed" &&
          !customer.location_manually_confirmed? && WaterImportLocation.address_for(customer) == entry.address_snapshot

        customer.apply_location!(latitude: latitude, longitude: longitude, status: "confirmed", manual: true)
        entry.update!(status: "confirmed", confirmed_by: current_user, confirmed_at: Time.current)
      end
      redirect_to super_admin_company_water_import_location_path(@company, @import), notice: "Ubicación confirmada."
    rescue ArgumentError, TypeError
      redirect_to super_admin_company_water_import_location_path(@company, @import), alert: "No se pudo confirmar: revisá las coordenadas y el domicilio actual."
    end

    private

    def reject_impersonation
      head :forbidden if impersonating? || session[:support_access_id].present?
    end

    def set_import
      @company = Company.find(params[:company_id])
      raise ActiveRecord::RecordNotFound unless @company.water_delivery?

      @import = WaterWorkbookV2Import.where(company: @company).find(params[:id])
    end
  end
end
