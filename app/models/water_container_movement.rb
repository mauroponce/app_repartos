class WaterContainerMovement < ApplicationRecord
  include TenantScoped

  belongs_to :customer
  belongs_to :stop, optional: true
  belongs_to :sync_operation, optional: true
  belongs_to :actor, class_name: "User", optional: true

  validates :size_liters, inclusion: { in: [ 12, 20 ] }
  validates :kind, inclusion: { in: %w[initial closure correction balance_correction] }
  validates :balance_before, :balance_after, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate :same_company

  private

  def same_company
    errors.add(:customer, "debe pertenecer a la misma empresa") if customer && customer.company_id != company_id
    errors.add(:stop, "debe pertenecer a la misma empresa") if stop && stop.company_id != company_id
    errors.add(:stop, "debe pertenecer al cliente") if stop && customer && stop.customer_id != customer.id
    errors.add(:sync_operation, "debe pertenecer a la misma empresa") if sync_operation && sync_operation.company_id != company_id
    errors.add(:sync_operation, "debe corresponder a la visita") if sync_operation && stop && sync_operation.stop_id.present? && sync_operation.stop_id != stop.id
    errors.add(:actor, "debe pertenecer a la misma empresa") if actor && actor.company_id != company_id
  end
end
