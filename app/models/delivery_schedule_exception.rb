class DeliveryScheduleException < ApplicationRecord
  include TenantIntegrity
  belongs_to :delivery_schedule

  validates :scheduled_date, presence: true, uniqueness: { scope: [ :company_id, :delivery_schedule_id ] }
  validates :reason, inclusion: { in: %w[omitted] }
  validate -> { same_company(:delivery_schedule) }
  validate :matches_weekday

  private

  def matches_weekday
    return unless scheduled_date && delivery_schedule
    errors.add(:scheduled_date, "no corresponde al día programado") unless scheduled_date.cwday == delivery_schedule.weekday
  end
end
