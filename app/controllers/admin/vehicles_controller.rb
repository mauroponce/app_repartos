module Admin
  class VehiclesController < BaseController
    before_action :set_vehicle, only: %i[edit update change_status]

    def index
      @vehicles = current_company.vehicles.includes(:usual_drivers).order(:name)
    end

    def new
      @vehicle = current_company.vehicles.new(status: "active", vehicle_type: "van")
      render layout: false if turbo_frame_request?
    end

    def create
      @vehicle = current_company.vehicles.new(vehicle_params)
      if @vehicle.save
        redirect_to admin_vehicles_path, notice: "Vehículo creado."
      else
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def edit
      render layout: false if turbo_frame_request?
    end

    def update
      if @vehicle.update(vehicle_params)
        redirect_to admin_vehicles_path, notice: "Vehículo actualizado."
      else
        render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def change_status
      new_status = params[:status].to_s
      if %w[active inactive].include?(new_status)
        @vehicle.update!(status: new_status)
        redirect_to admin_vehicles_path, notice: "Estado del vehículo actualizado."
      else
        redirect_to admin_vehicles_path, alert: "Estado inválido."
      end
    end

    private

    def set_vehicle
      @vehicle = current_company.vehicles.find(params[:id])
    end

    def vehicle_params
      params.require(:vehicle).permit(:name, :license_plate, :vehicle_type, :capacity_packages, :capacity_weight_kg, :status, :notes)
    end
  end
end
