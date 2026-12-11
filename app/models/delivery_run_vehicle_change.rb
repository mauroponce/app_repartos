class DeliveryRunVehicleChange < ApplicationRecord
  include TenantIntegrity
  belongs_to :delivery_run
  belongs_to :user
  belongs_to :from_vehicle, class_name: "Vehicle", optional: true
  belongs_to :to_vehicle, class_name: "Vehicle", optional: true
  validates :reason, presence: true, length: { maximum: 500 }
  validates :vehicle_version, presence: true
  validate -> { %i[delivery_run user from_vehicle to_vehicle].each { |association| same_company(association) } }
  before_update { errors.add(:base, "El cambio conserva su auditoría"); throw :abort }
  before_destroy { errors.add(:base, "El cambio conserva su auditoría"); throw :abort }
end
