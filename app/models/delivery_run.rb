class DeliveryRun < ApplicationRecord
  def self.automatic_name(driver:, date:)
    "#{driver ? "Ruta de #{driver.name}" : 'Sin repartidor'} · #{date.strftime('%d/%m/%Y')}"
  end

  include RoutingChangeHooks
  has_one :route_publication, dependent: :restrict_with_error
  has_one :manual_route_calculation, dependent: :restrict_with_error
  has_many :delivery_run_driver_changes, dependent: :restrict_with_error
  has_many :delivery_run_vehicle_changes, dependent: :restrict_with_error
  belongs_to :vehicle, optional: true
  belongs_to :weekly_route_template, optional: true
  scope :published_to_driver, -> { where.not(id: RoutePublication.where(state: %w[pending failed]).select(:delivery_run_id)) }
  has_many :route_optimization_proposals, dependent: :restrict_with_error
  validates :routing_origin, inclusion: { in: %w[company open] }
  include TenantIntegrity
  include OperationsUpdates
  include StatusAudited
  validates :vehicle_label, length: { maximum: 255 }
  validates :planning_departure, format: { with: /\A(?:[01]\d|2[0-3]):[0-5]\d\z/ }, allow_nil: true
  validate :protect_vehicle_label
  belongs_to :driver, class_name: "User", optional: true
  has_many :visits, -> { order(:position, :id) }, inverse_of: :delivery_run, dependent: :restrict_with_error
  has_many :delivery_orders, through: :visits
  enum :status, { draft: "draft", assigned: "assigned", in_progress: "in_progress", completed: "completed", cancelled: "cancelled" }, validate: true
  validates :scheduled_date, :name, presence: true
  validates :name, length: { maximum: 255 }
  validates :generation_key, uniqueness: { scope: :company_id }, allow_nil: true
  validate :valid_driver
  validate :valid_vehicle
  validate :generated_date_is_immutable
  validate :protect_history
  before_update :advance_assignment_version
  before_update :advance_vehicle_version

  def dispatchable?
    status.in?(%w[draft assigned in_progress])
  end

  def editable?
    (draft? || assigned?) && visits.includes(:delivery_items).all?(&:plannable?)
  end

  def routing_blocked?
    route_publication&.blocked? || false
  end

  # This is the same availability rule used by the driver's PWA: the run must
  # have left draft and no publication may still be pending or failed.
  def published_for_follow_up?
    status.in?(%w[assigned in_progress completed]) && !routing_blocked?
  end

  def effective_return_to_depot(origin: routing_origin)
    return false if origin == "open" || company.depot_latitude.nil? || company.depot_longitude.nil?

    routing_return_to_depot.nil? ? company.routing_return_to_depot : routing_return_to_depot
  end

  private

  def protect_vehicle_label
    if persisted? && will_save_change_to_vehicle_label? && !editable?
      errors.add(:vehicle_label, "no se puede cambiar una vez iniciada la hoja")
    end
  end

  def advance_assignment_version
    if will_save_change_to_driver_id? || will_save_change_to_scheduled_date? || (will_save_change_to_status? && cancelled?)
      self.assignment_version = assignment_version_in_database + 1
    end
  end

  def advance_vehicle_version
    self.vehicle_version = vehicle_version_in_database + 1 if will_save_change_to_vehicle_id?
  end

  def protect_history
    if routing_blocked? && status.in?(%w[in_progress completed]) && will_save_change_to_status?
      errors.add(:status, "esperá el recorrido definitivo o publicá el orden manual")
    end
    return unless persisted?
    activity_only = (changes_to_save.keys - %w[declared_started_at start_received_at declared_finished_at finish_received_at updated_at]).empty? && !cancelled?
    if %w[completed cancelled].include?(status_in_database) && has_changes_to_save? && !activity_only
      errors.add(:base, "La hoja finalizada conserva su historial")
    end
    if %w[in_progress completed cancelled].include?(status_in_database) && status.in?(%w[draft assigned])
      errors.add(:status, "no puede volver a planificación")
    end
    errors.add(:status, "requiere resolver todas las paradas") if completed? && visits.any?(&:pending?)
    errors.add(:status, "quitá primero las entregas pendientes de la hoja") if cancelled? && delivery_orders.pending.exists?
  end

  def valid_driver
    errors.add(:status, "requiere un repartidor") if assigned? && driver.nil?
    same_company(:driver)
    errors.add(:driver, "debe tener rol repartidor") if driver && !driver.driver?
    if driver&.inactive? && (new_record? || will_save_change_to_driver_id?)
      errors.add(:driver, "debe estar activo para asignarle un reparto")
    end
  end

  def valid_vehicle
    same_company(:vehicle)
    if vehicle&.inactive? && (new_record? || will_save_change_to_vehicle_id?)
      errors.add(:vehicle, "debe estar activo para asignarlo")
    end
    if persisted? && will_save_change_to_vehicle_id? && !dispatchable?
      errors.add(:vehicle, "no puede cambiarse en una hoja finalizada")
    end
  end

  def generated_date_is_immutable
    if persisted? && (generation_key.present? || visits.exists?) && will_save_change_to_scheduled_date?
      errors.add(:scheduled_date, "no se puede cambiar en un reparto generado")
    end
  end
end
