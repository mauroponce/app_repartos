module Admin
  class DriversController < BaseController
    before_action :set_driver, only: %i[edit update toggle_active]

    def index
      @drivers = current_company.drivers.includes(:usual_vehicle, :driver_absences).order(:name)
    end

    def new
      used_colors = current_company.drivers.pluck(:color)
      next_color = (User::DRIVER_COLORS - used_colors).first || User::DRIVER_COLORS.first
      @driver = current_company.users.new(role: "driver", active: true, color: next_color)
      @vehicles = current_company.vehicles.order(:name)
      render layout: false if turbo_frame_request?
    end

    def create
      @driver = current_company.users.new(driver_params.merge(role: "driver"))
      @driver.work_schedule = build_work_schedule
      pwd = params.dig(:user, :password).to_s
      if pwd.length < 10
        @driver.errors.add(:password, "debe tener al menos 10 caracteres")
        @vehicles = current_company.vehicles.order(:name)
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
        return
      end
      @driver.password = pwd
      @driver.password_confirmation = pwd

      if @driver.save
        redirect_to admin_drivers_path,
          notice: "Repartidor creado. Entregá la clave por un canal privado; no queda visible en la aplicación."
      else
        @vehicles = current_company.vehicles.order(:name)
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def edit
      @vehicles = current_company.vehicles.order(:name)
      render layout: false if turbo_frame_request?
    end

    def update
      attrs = driver_params
      if params.dig(:user, :password).present?
        if params.dig(:user, :password).length < 10
          @driver.errors.add(:password, "debe tener al menos 10 caracteres")
          @vehicles = current_company.vehicles.order(:name)
          render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
          return
        end
        attrs = attrs.merge(password: params.dig(:user, :password), password_confirmation: params.dig(:user, :password))
      end
      @driver.assign_attributes(attrs)
      @driver.work_schedule = build_work_schedule if params[:work_schedule].present?

      if @driver.save
        @driver.sessions.delete_all if params.dig(:user, :password).present?
        redirect_to admin_drivers_path, notice: "Repartidor actualizado."
      else
        @vehicles = current_company.vehicles.order(:name)
        render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def toggle_active
      became_active = !@driver.active?
      @driver.update!(active: became_active)
      unassign_driver_routes! unless became_active
      redirect_to admin_drivers_path, notice: became_active ? "Repartidor reactivado." : "Repartidor desactivado y sus paradas quedaron sin asignar."
    end

    private

    def set_driver
      @driver = current_company.drivers.find(params[:id])
    end

    def unassign_driver_routes!
      @driver.assigned_delivery_routes
        .active
        .where(status: %w[draft published in_progress])
        .includes(:stops)
        .find_each do |route|
          ActiveRecord::Base.transaction do
            has_closed = route.stops.any?(&:closed?)
            route.stops.where(status: "pending").update_all(
              delivery_route_id: nil,
              position: 0,
              estimated_arrival_time: nil,
              out_of_window: false
            )
            route.update!(status: "cancelled", driver_id: nil, vehicle_id: nil) unless has_closed
          end
        end
    end

    def driver_params
      params.require(:user).permit(:name, :email_address, :phone, :color, :usual_vehicle_id, :active)
    end

    def build_work_schedule
      raw = params[:work_schedule]
      return {} unless raw.is_a?(ActionController::Parameters) || raw.is_a?(Hash)

      (1..7).each_with_object({}) do |day, hash|
        cfg = raw[day.to_s]
        next unless cfg
        enabled = ActiveModel::Type::Boolean.new.cast(cfg[:enabled])
        hash[day.to_s] = {
          "enabled" => enabled,
          "start" => cfg[:start].presence || "08:00",
          "end" => cfg[:end].presence || "17:00"
        }
      end
    end
  end
end
