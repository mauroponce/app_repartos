class WeeklyRouteMember < ApplicationRecord
  include TenantIntegrity

  belongs_to :weekly_route_template
  belongs_to :delivery_schedule

  validates :position, numericality: { only_integer: true, greater_than: 0 }
  validates :delivery_schedule_id, uniqueness: { scope: [ :company_id, :weekly_route_template_id ] }
  validate -> { same_company(:weekly_route_template) }
  validate -> { same_company(:delivery_schedule) }
  validate :same_weekday

  private

  def same_weekday
    if weekly_route_template && delivery_schedule && weekly_route_template.weekday != delivery_schedule.weekday
      errors.add(:delivery_schedule, "debe corresponder al mismo día de la semana")
    end
  end
end
