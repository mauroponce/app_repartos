class WaterAccountEntry < ApplicationRecord
  include TenantScoped

  belongs_to :customer
  belongs_to :stop, optional: true
  belongs_to :water_closure_correction, optional: true
  belongs_to :payment, class_name: "WaterPayment", optional: true
  belongs_to :actor, class_name: "User", optional: true

  validates :kind, inclusion: { in: %w[opening sale payment adjustment reversal] }
  validates :amount, numericality: { other_than: 0 }
  validates :office_request_id, format: { with: /\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i }, allow_nil: true
  validate :same_company
  validate :kind_matches_amount
  before_update :prevent_changes
  before_destroy :prevent_changes

  def occurred_at
    payment&.received_at || (stop&.completed_at if kind == "sale") || created_at
  end

  private

  def kind_matches_amount
    return if amount.nil?

    errors.add(:amount, "debe ser positivo para una venta") if kind == "sale" && !amount.positive?
    errors.add(:amount, "debe ser negativo para un pago") if kind == "payment" && !amount.negative?
    errors.add(:stop, "es obligatoria para una venta") if kind == "sale" && stop.nil?
    errors.add(:payment, "es obligatorio para un pago") if kind == "payment" && payment.nil?
    errors.add(:reason, "es obligatorio para un ajuste o reversión") if %w[adjustment reversal].include?(kind) && reason.blank?
  end

  def prevent_changes
    errors.add(:base, "Los movimientos de cuenta no se editan ni se borran")
    throw :abort
  end

  def same_company
    if water_closure_correction && (water_closure_correction.company_id != company_id || water_closure_correction.stop_id != stop_id)
      errors.add(:water_closure_correction, "debe corresponder a la empresa y a la visita")
    end
    errors.add(:customer, "debe pertenecer a la empresa") if customer && customer.company_id != company_id
    errors.add(:stop, "debe pertenecer al cliente") if stop && (stop.company_id != company_id || stop.customer_id != customer_id)
    errors.add(:payment, "debe pertenecer al cliente") if payment && (payment.company_id != company_id || payment.customer_id != customer_id)
    errors.add(:actor, "debe pertenecer a la empresa") if actor && actor.company_id != company_id
  end
end
