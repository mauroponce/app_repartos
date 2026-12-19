class Vehicle < ApplicationRecord
  include TenantScoped

  TYPES = %w[van truck car motorcycle other].freeze
  TYPE_LABELS = {
    "van" => "Utilitario",
    "truck" => "Camión",
    "car" => "Auto",
    "motorcycle" => "Moto",
    "other" => "Otro"
  }.freeze

  STATUSES = %w[active maintenance inactive].freeze
  STATUS_LABELS = {
    "active" => "Disponible",
    "maintenance" => "En taller",
    "inactive" => "Inactivo"
  }.freeze

  has_many :usual_drivers, class_name: "User", foreign_key: :usual_vehicle_id, dependent: :nullify
  has_many :delivery_routes, dependent: :nullify
  has_many :incidents, dependent: :nullify

  normalizes :license_plate, with: ->(p) { p.to_s.strip.upcase.presence }

  validates :name, presence: true, length: { maximum: 80 }
  validates :license_plate, uniqueness: { scope: :company_id }, allow_nil: true
  validates :vehicle_type, inclusion: { in: TYPES }
  validates :status, inclusion: { in: STATUSES }
  validates :capacity_packages, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :capacity_weight_kg, numericality: { greater_than: 0 }, allow_nil: true

  scope :available, -> { where(status: "active").order(:name) }

  def display_name
    [ name, license_plate ].compact_blank.join(" · ")
  end

  def blocked_by_incident_on?(date)
    incidents.active_cases.where(scheduled_date: date, vehicle_blocked: true).exists?
  end
end
