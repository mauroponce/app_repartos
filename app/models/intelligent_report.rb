class IntelligentReport < ApplicationRecord
  include TenantScoped

  validates :period_kind, inclusion: { in: %w[daily weekly monthly] }
  validates :period_start, :period_end, presence: true
  validates :period_start, uniqueness: { scope: [ :company_id, :period_kind ] }
  validate :valid_period

  def valid_period
    errors.add(:period_end, "debe ser posterior al inicio") if period_start && period_end && period_end < period_start
  end

  def refresh!
    with_lock do
      update!(snapshot: IntelligentReports::Build.new(company: company, from: period_start, to: period_end,
        kind: period_kind).call, generated_at: Time.current)
    end
    self
  end
end
