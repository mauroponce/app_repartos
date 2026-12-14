class WeeklyRouteException < ApplicationRecord
  belongs_to :company

  validates :series_key, :scheduled_date, presence: true
  validates :kind, inclusion: { in: %w[skip stop] }
  validates :scheduled_date, uniqueness: { scope: [ :company_id, :series_key ] }
end
