class RouteReconciliation < ApplicationRecord
  include TenantScoped

  belongs_to :delivery_route
  belongs_to :confirmed_by, class_name: "User"

  validates :expected_cash, :counted_cash, :collected_total, numericality: { greater_than_or_equal_to: 0 }
  validates :reason, presence: true, if: -> { difference.to_d != 0 }
  validate :same_company

  def needs_review?(stops: nil)
    stops ||= delivery_route.stops.where.not(status: "skipped").to_a
    collections_snapshot != self.class.snapshot_for(stops)
  end

  def self.snapshot_for(stops)
    stops = stops.to_a
    if stops.first&.company&.water_delivery?
      return {
        "version" => 2,
        "stops" => stops.each_with_object({}) do |stop, snapshot|
          snapshot[stop.id.to_s] = {
            "status" => stop.status,
            "entries" => stop.water_account_entries.sort_by(&:id).map { |entry| [ entry.id, entry.kind, entry.amount.to_s("F") ] },
            "payments" => stop.water_payments.sort_by(&:id).map do |payment|
              [ payment.id, payment.amount.to_s("F"), payment.method, payment.status, payment.source ]
            end
          }
        end
      }
    end

    stops.each_with_object({}) do |stop, snapshot|
      snapshot[stop.id.to_s] = {
        "amount" => stop.collected_amount.to_d.to_s("F"),
        "method" => stop.payment_method
      }
    end
  end

  private

  def same_company
    errors.add(:delivery_route, "debe pertenecer a la misma empresa") if delivery_route && delivery_route.company_id != company_id
    errors.add(:confirmed_by, "debe pertenecer a la misma empresa") if confirmed_by && confirmed_by.company_id != company_id
  end
end
