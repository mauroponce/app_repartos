class VehiclesController < ManagementController
  layout "admin_v2"
  before_action :set_vehicle, only: %i[edit update]
  before_action :load_directory, only: %i[index new edit]

  def index
  end

  def new
    @vehicle = Current.company.vehicles.new
    @vehicle.kind = "utility"
    @unavailability_date = nil
  end

  def create
    @vehicle = Current.company.vehicles.new(vehicle_params)
    @unavailability_date = params.dig(:vehicle, :unavailability_date).presence
    if save_vehicle
      redirect_to vehicles_path, notice: "Vehículo agregado a la flota.", status: :see_other
    else
      load_directory
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @unavailability = @vehicle.vehicle_unavailabilities.where(on_date: @date..).order(:on_date).first
    @unavailability_date = @unavailability&.on_date
  end

  def update
    @vehicle.assign_attributes(vehicle_params)
    @unavailability_date = params.dig(:vehicle, :unavailability_date).presence
    @unavailability_id = params.dig(:vehicle, :unavailability_id).presence
    if save_vehicle
      redirect_to vehicles_path, notice: "Vehículo actualizado.", status: :see_other
    else
      load_directory
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def load_directory
    @v2_page = :vehicles
    @date = params[:date].present? ? Date.iso8601(params[:date]) : Current.company.local_date
    @vehicles = Current.company.vehicles.includes(:usual_drivers).order(:id)
    @drivers = Current.company.users.driver.active.includes(:driver_work_periods).to_a
    @projection = PlanningOccurrences.new(company: Current.company, from: @date, to: @date)
    unavailable_ids = Current.company.vehicle_unavailabilities.where(on_date: @date).pluck(:vehicle_id).to_set
    assigned_ids = @projection.routes.filter_map(&:vehicle_id).to_set
    @vehicle_statuses = @vehicles.to_h do |vehicle|
      state = if vehicle.inactive? then "Inactivo"
      elsif vehicle.shop? then "En taller"
      elsif unavailable_ids.include?(vehicle.id) then "No disponible"
      elsif assigned_ids.include?(vehicle.id) then "Con ruta"
      else "Disponible"
      end
      [ vehicle.id, state ]
    end
    @available_vehicles = @vehicle_statuses.values.count("Disponible")
  rescue Date::Error
    raise ActionController::BadRequest, "Fecha inválida"
  end

  def set_vehicle
    @vehicle = Current.company.vehicles.find(params[:id])
  end

  def vehicle_params
    params.expect(vehicle: %i[name license_plate kind status capacity_quantity capacity_unit package_capacity mileage_km notes])
  end

  def save_vehicle
    on_date = Date.iso8601(@unavailability_date.to_s) if @unavailability_date.present?
    if Current.company.vehicles_enabled? && Current.company.capacity_control_enabled? && @vehicle.package_capacity.nil?
      @vehicle.errors.add(:package_capacity, "ingresá la capacidad máxima en paquetes")
      return false
    end
    if @unavailability_id.present? && !Current.company.vehicle_unavailabilities.exists?(id: @unavailability_id, vehicle_id: @vehicle.id)
      @vehicle.errors.add(:base, "La indisponibilidad cambió")
      return false
    end
    ids = Array(params.dig(:vehicle, :usual_driver_ids)).reject(&:blank?).map(&:to_s).uniq
    drivers = Current.company.users.driver.where(id: ids).to_a
    if drivers.size != ids.size
      @vehicle.errors.add(:base, "Elegí conductores de esta empresa")
      return false
    end
    Current.company.with_lock do
      @vehicle.save!
      Current.company.users.driver.active.where(usual_vehicle_id: @vehicle.id).where.not(id: ids).each { |driver| driver.update!(usual_vehicle: nil) }
      drivers.each { |driver| driver.update!(usual_vehicle: @vehicle) }
      if @unavailability_id.present?
        entry = Current.company.vehicle_unavailabilities.find(@unavailability_id)
        on_date ? entry.update!(on_date: on_date) : entry.destroy!
      elsif on_date
        Current.company.vehicle_unavailabilities.create!(vehicle: @vehicle, on_date: on_date)
      end
    end
    true
  rescue Date::Error
    @vehicle.errors.add(:base, "Elegí una fecha válida")
    false
  rescue ActiveRecord::RecordInvalid
    false
  end
end
