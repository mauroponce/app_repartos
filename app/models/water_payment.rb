class WaterPayment < ApplicationRecord
  include TenantScoped

  RECEIPT_CONTENT_TYPES = %w[image/jpeg image/png image/webp application/pdf].freeze
  MAX_RECEIPT_SIZE = 10.megabytes

  belongs_to :customer
  belongs_to :stop, optional: true
  belongs_to :delivery_route, optional: true
  belongs_to :sync_operation, optional: true
  belongs_to :actor, class_name: "User", optional: true
  belongs_to :reviewed_by, class_name: "User", optional: true
  has_one :account_entry, class_name: "WaterAccountEntry", foreign_key: :payment_id, dependent: :restrict_with_error
  has_one_attached :receipt

  validates :method, inclusion: { in: %w[cash transfer] }
  validates :status, inclusion: { in: %w[pending confirmed rejected] }
  validates :source, inclusion: { in: %w[driver office] }
  validates :amount, numericality: { greater_than: 0 }
  validates :received_at, presence: true
  validates :office_request_id, format: { with: /\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i }, allow_nil: true
  validate :same_company
  validate :cash_is_confirmed
  validate :validate_receipt
  validate :immutable_payment_details, on: :update
  before_destroy :prevent_destroy

  private

  def validate_receipt
    return unless receipt.attached?

    unless RECEIPT_CONTENT_TYPES.include?(receipt.blob.content_type)
      errors.add(:receipt, "debe ser una imagen JPEG, PNG, WebP o un PDF")
    end
    if receipt.blob.byte_size.zero? || receipt.blob.byte_size > MAX_RECEIPT_SIZE
      errors.add(:receipt, "no puede estar vacío ni superar los 10 MB")
    end
  end

  def immutable_payment_details
    columns = %w[company_id customer_id stop_id delivery_route_id sync_operation_id actor_id amount method source reference received_at office_request_id]
    if columns.any? { |column| will_save_change_to_attribute?(column) }
      errors.add(:base, "Los datos del pago no se editan; registrá un ajuste")
    end
    if will_save_change_to_status? && (status_in_database != "pending" || !%w[confirmed rejected].include?(status))
      errors.add(:status, "sólo puede revisarse una transferencia pendiente")
    end
  end

  def prevent_destroy
    errors.add(:base, "Los pagos no se borran")
    throw :abort
  end

  def cash_is_confirmed
    errors.add(:status, "debe estar confirmado para efectivo") if method == "cash" && status != "confirmed"
  end

  def same_company
    errors.add(:customer, "debe pertenecer a la empresa") if customer && customer.company_id != company_id
    errors.add(:stop, "debe pertenecer al cliente") if stop && (stop.company_id != company_id || stop.customer_id != customer_id)
    errors.add(:delivery_route, "debe pertenecer a la empresa") if delivery_route && delivery_route.company_id != company_id
    errors.add(:delivery_route, "debe coincidir con la visita") if new_record? && stop && delivery_route && stop.delivery_route_id != delivery_route_id
    errors.add(:delivery_route, "debe estar asignada al repartidor") if new_record? && source == "driver" && delivery_route && delivery_route.driver_id != actor_id
    errors.add(:sync_operation, "debe pertenecer a la empresa") if sync_operation && sync_operation.company_id != company_id
    errors.add(:sync_operation, "debe corresponder al actor") if sync_operation && actor && sync_operation.user_id != actor.id
    errors.add(:sync_operation, "debe corresponder a la visita") if sync_operation && stop && sync_operation.stop_id.present? && sync_operation.stop_id != stop.id
    errors.add(:actor, "debe pertenecer a la empresa") if actor && actor.company_id != company_id
    errors.add(:reviewed_by, "debe pertenecer a la empresa") if reviewed_by && reviewed_by.company_id != company_id
  end
end
