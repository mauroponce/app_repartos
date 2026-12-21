class DeliveryAttempt < ApplicationRecord
  include TenantScoped

  belongs_to :delivery
  belongs_to :stop

  validates :delivery_id, uniqueness: { scope: :stop_id }
  validate :same_company_and_customer

  private

  def same_company_and_customer
    errors.add(:delivery, "debe pertenecer a la misma empresa") if delivery && delivery.company_id != company_id
    if stop && (stop.company_id != company_id || (delivery && (stop.customer_id != delivery.customer_id ||
        (stop.scheduled_date && delivery.scheduled_date && stop.scheduled_date < delivery.scheduled_date))))
      errors.add(:stop, "debe corresponder a la misma empresa, cliente y fecha original o posterior")
    end
  end
end
