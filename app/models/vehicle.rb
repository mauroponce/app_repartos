class Vehicle < ApplicationRecord
  include OperationsUpdates
  include TenantIntegrity

  KINDS = { "utility" => "Utilitario", "van" => "Furgón", "truck" => "Camión", "car" => "Auto", "motorcycle" => "Moto" }.freeze

  has_many :usual_drivers, class_name: "User", foreign_key: :usual_vehicle_id, inverse_of: :usual_vehicle, dependent: :restrict_with_error
  has_many :delivery_runs, dependent: :restrict_with_error
  has_many :vehicle_unavailabilities, dependent: :restrict_with_error
  validates :package_capacity, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  has_many :vehicle_changes_from, class_name: "DeliveryRunVehicleChange", foreign_key: :from_vehicle_id, dependent: :restrict_with_error
  has_many :vehicle_changes_to, class_name: "DeliveryRunVehicleChange", foreign_key: :to_vehicle_id, dependent: :restrict_with_error

  enum :status, { active: "active", shop: "shop", inactive: "inactive" }, validate: true
  validates :name, presence: true, length: { maximum: 255 }
  validates :license_plate, length: { maximum: 32 }, allow_nil: true
  validates :mileage_km, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :notes, length: { maximum: 180 }
  validates :kind, inclusion: { in: KINDS.keys }
  validates :capacity_quantity, numericality: { greater_than: 0 }, allow_nil: true
  validates :capacity_unit, length: { maximum: 40 }
  validate :capacity_has_unit
  validate :unique_normalized_plate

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

  def unique_normalized_plate
    return if license_plate.blank?
    key = license_plate.upcase.gsub(/[^A-Z0-9]/, "")
    if key.blank?
      errors.add(:license_plate, "debe incluir letras o números")
    elsif company
      others = company.vehicles.where("regexp_replace(upper(license_plate), '[^A-Z0-9]', '', 'g') = ?", key)
      others = others.where.not(id: id) if persisted?
      errors.add(:license_plate, "ya está registrada en esta empresa") if others.exists?
    end
  end
end
