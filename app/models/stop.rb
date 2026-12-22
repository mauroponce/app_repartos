class Stop < ApplicationRecord
  include TenantScoped
  include TimeWindowable

  STATUSES = %w[pending delivered partially_delivered not_delivered rescheduled skipped].freeze
  STATUS_LABELS = {
    "pending" => "Pendiente",
    "delivered" => "Entregado",
    "partially_delivered" => "Entrega parcial",
    "not_delivered" => "No entregado",
    "rescheduled" => "Reprogramado",
    "skipped" => "Omitido"
  }.freeze

  FAILURE_REASONS = {
    "absent" => "Ausente / No atiende",
    "closed" => "Comercio cerrado",
    "rejected" => "Rechazó el pedido",
    "address_not_found" => "Domicilio no encontrado",
    "other" => "Otro motivo"
  }.freeze

  PAYMENT_METHODS = {
    "cash" => "Efectivo",
    "transfer" => "Transferencia",
    "check" => "Cheque",
    "other" => "Otro"
  }.freeze

  belongs_to :delivery_route, optional: true
  belongs_to :customer
  belongs_to :customer_schedule, optional: true
  belongs_to :closed_by, class_name: "User", optional: true
  has_many :stop_evidences, dependent: :destroy
  has_many :deliveries, dependent: :restrict_with_error
  has_many :delivery_attempts, dependent: :restrict_with_error
  has_many :attempted_deliveries, through: :delivery_attempts, source: :delivery
  has_many :sync_operations, dependent: :nullify
  has_many :incidents, -> { order(reported_at: :desc, id: :desc) }, dependent: :nullify
  has_many :water_container_movements, dependent: :restrict_with_error

  validates :scheduled_date, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :failure_reason, inclusion: { in: FAILURE_REASONS.keys }, allow_blank: true
  validates :payment_method, inclusion: { in: PAYMENT_METHODS.keys }, allow_blank: true
  validates :packages_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :weight_kg, :amount_to_collect, :collected_amount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :water_planned_20l, :water_planned_12l, :water_delivered_20l, :water_delivered_12l,
    :water_returned_20l, :water_returned_12l, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :water_unit_price_20l, :water_unit_price_12l, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :customer_belongs_to_same_company
  validate :delivery_route_belongs_to_same_company
  validate :delivery_route_matches_scheduled_date
  validate :collection_has_consistent_payment_method

  scope :for_date, ->(date) { where(scheduled_date: date) }
  scope :unassigned, -> { where(delivery_route_id: nil).where.not(status: "skipped") }
  scope :active_for_day, -> { where.not(status: "skipped") }
  scope :ordered, -> { order(:position, :id) }

  def closed?
    %w[delivered partially_delivered not_delivered rescheduled].include?(status)
  end

  def one_off?
    customer_schedule_id.nil?
  end

  def coordinates
    customer.coordinates
  end

  def water_pending_20l
    [ water_planned_20l - water_delivered_20l, 0 ].max
  end

  def water_pending_12l
    [ water_planned_12l - water_delivered_12l, 0 ].max
  end

  def water_delivered_value
    water_delivered_20l * water_unit_price_20l.to_d + water_delivered_12l * water_unit_price_12l.to_d
  end

  def water_pending_value
    water_pending_20l * water_unit_price_20l.to_d + water_pending_12l * water_unit_price_12l.to_d
  end

  def water_delivered_balance
    [ water_delivered_value - collected_amount.to_d, 0.to_d ].max
  end

  def water_retry_amount
    prepaid_for_pending = [ collected_amount.to_d - water_delivered_value, 0.to_d ].max
    [ water_pending_value - prepaid_for_pending, 0.to_d ].max
  end

  def google_maps_url
    return nil unless customer.located?
    "https://www.google.com/maps/dir/?api=1&destination=#{customer.latitude},#{customer.longitude}"
  end

  def waze_url
    return nil unless customer.located?
    "https://waze.com/ul?ll=#{customer.latitude},#{customer.longitude}&navigate=yes"
  end

  private

  def collection_has_consistent_payment_method
    if collected_amount.to_d.positive? && payment_method.blank?
      errors.add(:payment_method, "es obligatorio cuando hay un importe cobrado")
    elsif !collected_amount.to_d.positive? && payment_method.present?
      errors.add(:payment_method, "requiere un importe cobrado positivo")
    end
  end

  def customer_belongs_to_same_company
    return if customer.blank? || company_id.blank?

    if customer.company_id != company_id
      errors.add(:customer, "debe pertenecer a la misma empresa")
    end
  end

  def delivery_route_belongs_to_same_company
    return if delivery_route.blank? || company_id.blank?

    if delivery_route.company_id != company_id
      errors.add(:delivery_route, "debe pertenecer a la misma empresa")
    end
  end

  def delivery_route_matches_scheduled_date
    return if delivery_route.blank? || scheduled_date.blank?
    errors.add(:delivery_route, "debe tener la misma fecha que la parada") if delivery_route.scheduled_date != scheduled_date
  end
end
