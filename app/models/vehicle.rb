class Vehicle < ApplicationRecord
  include OperationsUpdates
  include TenantIntegrity

  KINDS = { "car" => "Auto", "van" => "Camioneta", "truck" => "Camión", "other" => "Otro" }.freeze

  belongs_to :usual_driver, class_name: "User", optional: true
  has_many :delivery_runs, dependent: :restrict_with_error
  has_many :vehicle_changes_from, class_name: "DeliveryRunVehicleChange", foreign_key: :from_vehicle_id, dependent: :restrict_with_error
  has_many :vehicle_changes_to, class_name: "DeliveryRunVehicleChange", foreign_key: :to_vehicle_id, dependent: :restrict_with_error

  enum :status, { active: "active", inactive: "inactive" }, validate: true
  validates :name, presence: true, length: { maximum: 255 }
  validates :license_plate, length: { maximum: 32 }, uniqueness: { scope: :company_id }, allow_nil: true
  validates :kind, inclusion: { in: KINDS.keys }
  validates :capacity_quantity, numericality: { greater_than: 0 }, allow_nil: true
  validates :capacity_unit, length: { maximum: 40 }
  validate :capacity_has_unit
  validate -> { same_company(:usual_driver) }
  validate -> { errors.add(:usual_driver, "debe ser repartidor") if usual_driver && !usual_driver.driver? }

  normalizes :name, with: ->(value) { value.strip }
  normalizes :license_plate, with: ->(value) { value.to_s.strip.upcase.presence }
  normalizes :capacity_unit, with: ->(value) { value.to_s.strip.presence }

  scope :available, -> { active }

  def label
    [ name, license_plate ].compact.join(" · ")
  end

  private

  def capacity_has_unit
    errors.add(:capacity_unit, "indicá cantidad y unidad juntas") if capacity_quantity.present? != capacity_unit.present?
  end
end
