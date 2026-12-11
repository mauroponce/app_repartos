class DeliveryRunDriverChange < ApplicationRecord
  include TenantIntegrity
  belongs_to :delivery_run
  belongs_to :user
  belongs_to :from_driver, class_name: "User", optional: true
  belongs_to :to_driver, class_name: "User"
  validates :reason, presence: true, length: { maximum: 500 }
  validates :assignment_version, presence: true
  validate -> { %i[delivery_run user from_driver to_driver].each { |association| same_company(association) } }
  before_update { errors.add(:base, "El cambio conserva su auditoría"); throw :abort }
  before_destroy { errors.add(:base, "El cambio conserva su auditoría"); throw :abort }
end
