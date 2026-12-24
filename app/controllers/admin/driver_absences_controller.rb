module Admin
  class DriverAbsencesController < BaseController
    before_action :set_driver

    def index
      @absences = @driver.driver_absences
        .includes(:replacement_driver)
        .order(starts_on: :desc)
      @replacement_drivers = current_company.drivers.active.where.not(id: @driver.id).order(:name)
      @new_absence = @driver.driver_absences.new(
        company: current_company,
        starts_on: Date.current,
        ends_on: Date.current
      )
    end

    def check_conflicts
      replacement_id = params[:replacement_driver_id].presence
      starts_on = parse_date(params[:starts_on])
      ends_on = parse_date(params[:ends_on])

      if replacement_id.blank? || starts_on.nil? || ends_on.nil? || ends_on < starts_on
        render json: { conflicts: [] }
        return
      end

      replacement = current_company.drivers.find_by(id: replacement_id)
      unless replacement
        render json: { conflicts: [] }
        return
      end

      routes = current_company.delivery_routes
        .active
        .includes(:stops)
        .where(driver_id: replacement.id, scheduled_date: starts_on..ends_on)
        .order(:scheduled_date, :id)

      conflicts = routes.map do |route|
        {
          id: route.id,
          date: I18n.l(route.scheduled_date, format: :default),
          name: route.display_name,
          status: DeliveryRoute::STATUS_LABELS[route.status] || route.status,
          stops_count: route.stops.count { |s| s.status != "skipped" }
        }
      end

      render json: {
        driver_name: replacement.name,
        conflicts: conflicts
      }
    end

    def create
      @new_absence = @driver.driver_absences.new(absence_params.merge(company: current_company))
      begin
        current_company.with_lock do
          @new_absence.save!
          if @new_absence.replacement_driver.present? && ActiveModel::Type::Boolean.new.cast(params[:reassign_existing_routes])
            replacement = @new_absence.replacement_driver
            unless replacement.active? && replacement.driver? && replacement.company_id == current_company.id
              raise ArgumentError, "El reemplazo debe ser un repartidor activo de la misma empresa."
            end
            routes = current_company.delivery_routes.active
              .where(driver_id: @driver.id, scheduled_date: @new_absence.starts_on..@new_absence.ends_on)
              .includes(:stops).order(:scheduled_date, :id).to_a
            routes.each do |route|
              unless route.editable? && route.stops.none?(&:closed?)
                raise ArgumentError, "La ruta del #{I18n.l(route.scheduled_date)} está en curso, finalizada o tiene visitas cerradas."
              end
            end
            routes.each do |route|
              Planning::ReassignDriver.new(delivery_route: route, new_driver: replacement, actor: current_user).call
            end
          end
        end

        redirect_to admin_driver_absences_path(@driver), notice: "Ausencia registrada."
      rescue ActiveRecord::RecordInvalid, ArgumentError => error
        @new_absence.errors.add(:base, error.message) if @new_absence.errors.empty?
        @absences = @driver.driver_absences.where.not(id: nil).includes(:replacement_driver).order(starts_on: :desc)
        @replacement_drivers = current_company.drivers.active.where.not(id: @driver.id).order(:name)
        flash.now[:alert] = @new_absence.errors.full_messages.to_sentence
        render :index, status: :unprocessable_entity
      end
    end

    def destroy
      absence = @driver.driver_absences.find(params[:id])
      if current_company.water_delivery?
        current_company.with_lock { absence.destroy! }
      else
        absence.destroy!
      end
      redirect_to admin_driver_absences_path(@driver), notice: "Ausencia eliminada."
    end

    private

    def set_driver
      @driver = current_company.drivers.find(params[:driver_id])
    end

    def absence_params
      params.require(:driver_absence).permit(:replacement_driver_id, :starts_on, :ends_on, :reason, :notes)
    end

    def parse_date(value)
      Date.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
