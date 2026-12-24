class DriverAbsence < ApplicationRecord
  include TenantScoped

  REASONS = %w[sick vacation day_off other].freeze
  REASON_LABELS = {
    "sick" => "Licencia médica",
    "vacation" => "Vacaciones",
    "day_off" => "Franco / Día libre",
    "other" => "Otro motivo"
  }.freeze

  belongs_to :driver, class_name: "User"
  belongs_to :replacement_driver, class_name: "User", optional: true

  validates :starts_on, :ends_on, presence: true
  validates :reason, inclusion: { in: REASONS }
  validate :validate_dates_and_drivers

  scope :covering_date, ->(date) { where("starts_on <= ? AND ends_on >= ?", date, date) }

  private

  def validate_dates_and_drivers
    if starts_on.present? && ends_on.present? && ends_on < starts_on
      errors.add(:ends_on, "debe ser igual o posterior a la fecha de inicio")
    end
    if driver.present? && driver.company_id != company_id
      errors.add(:driver, "debe pertenecer a la empresa")
    end
    if replacement_driver.present?
      errors.add(:replacement_driver, "no puede ser el mismo repartidor") if replacement_driver_id == driver_id
      errors.add(:replacement_driver, "debe pertenecer a la empresa") if replacement_driver.company_id != company_id
      errors.add(:replacement_driver, "debe ser un repartidor activo") unless replacement_driver.driver? && replacement_driver.active?
    end
  end
end
