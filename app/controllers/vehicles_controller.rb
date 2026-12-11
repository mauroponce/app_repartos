class VehiclesController < ManagementController
  before_action :set_vehicle, only: %i[edit update]

  def index
    @vehicles = Current.company.vehicles.includes(:usual_driver).order(:name, :id)
  end

  def new
    @vehicle = Current.company.vehicles.new
  end

  def create
    @vehicle = Current.company.vehicles.new(vehicle_params)
    if @vehicle.save
      redirect_to vehicles_path, notice: "Vehículo agregado a la flota.", status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if @vehicle.update(vehicle_params)
      redirect_to vehicles_path, notice: "Vehículo actualizado.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def set_vehicle
    @vehicle = Current.company.vehicles.find(params[:id])
  end

  def vehicle_params
    values = params.expect(vehicle: %i[name license_plate kind status capacity_quantity capacity_unit usual_driver_id])
    values[:usual_driver_id] = nil if values[:usual_driver_id].blank?
    values
  end
end
