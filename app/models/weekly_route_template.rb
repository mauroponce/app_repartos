class WeeklyRouteTemplate < ApplicationRecord
  include TenantIntegrity

  belongs_to :driver, class_name: "User", optional: true
  belongs_to :vehicle, optional: true
  has_many :weekly_route_members, -> { order(:position, :id) }, dependent: :restrict_with_error
  has_many :delivery_schedules, through: :weekly_route_members
  has_many :delivery_runs, dependent: :restrict_with_error

  validates :series_key, :name, :planning_departure, :routing_origin, :effective_from, presence: true
  validates :weekday, inclusion: { in: 1..7 }
  validates :routing_origin, inclusion: { in: %w[company open] }
  validates :planning_departure, format: { with: /\A(?:[01]\d|2[0-3]):[0-5]\d\z/ }
  validates :series_key, uniqueness: { scope: [ :company_id, :effective_from ] }
  validate -> { same_company(:driver) }
  validate -> { errors.add(:driver, "debe ser repartidor") if driver && !driver.driver? }
  validate -> { same_company(:vehicle) }
  validate :coherent_dates

  scope :applicable_on, ->(date) { where(weekday: date.cwday).where("effective_from <= ? AND (effective_until IS NULL OR effective_until >= ?)", date, date) }

  def generation_key_for(date)
    "weekly:#{series_key}:#{date.iso8601}"
  end

  private

  def coherent_dates
    errors.add(:effective_from, "debe coincidir con el día de la ruta") if effective_from && weekday && effective_from.cwday != weekday
    errors.add(:effective_until, "debe ser posterior al inicio") if effective_until && effective_from && effective_until < effective_from
  end
end
