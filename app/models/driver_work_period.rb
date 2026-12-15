class DriverWorkPeriod < ApplicationRecord
  include TenantIntegrity

  belongs_to :driver, class_name: "User"

  validates :weekday, inclusion: { in: 1..7 }
  validates :starts_at_minute, numericality: { only_integer: true, in: 0..1439 }
  validates :ends_at_minute, numericality: { only_integer: true, in: 1..1440 }
  validates :driver_id, uniqueness: { scope: [ :company_id, :weekday ] }
  validate -> { same_company(:driver) }
  validate do
    errors.add(:driver, "debe ser repartidor") if driver && !driver.driver?
    if starts_at_minute && ends_at_minute && starts_at_minute >= ends_at_minute
      errors.add(:ends_at_minute, "debe ser posterior al ingreso")
    end
  end
end
