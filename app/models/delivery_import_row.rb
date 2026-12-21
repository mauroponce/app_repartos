class DeliveryImportRow < ApplicationRecord
  include TenantScoped

  belongs_to :delivery_import
  belongs_to :customer, optional: true
  belongs_to :delivery, optional: true

  validates :status, inclusion: { in: %w[review ready duplicate update conflict invalid excluded created updated] }
  validates :row_number, numericality: { only_integer: true, greater_than: 1 }
  validate :same_company

  private

  def same_company
    errors.add(:delivery_import, "debe pertenecer a la misma empresa") if delivery_import && delivery_import.company_id != company_id
    errors.add(:customer, "debe pertenecer a la misma empresa") if customer && customer.company_id != company_id
    errors.add(:delivery, "debe pertenecer a la misma empresa") if delivery && delivery.company_id != company_id
  end
end
