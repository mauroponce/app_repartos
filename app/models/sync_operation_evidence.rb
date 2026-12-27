class SyncOperationEvidence < ApplicationRecord
  include TenantScoped

  belongs_to :sync_operation
  belongs_to :resolved_payment, class_name: "WaterPayment", optional: true
  belongs_to :resolved_by, class_name: "User", optional: true
  scope :pending_receipts, -> { where(kind: "payment_receipt", resolved_at: nil) }
  has_one_attached :file
  validates :evidence_uuid, presence: true, uniqueness: { scope: :company_id }
  validates :kind, inclusion: { in: StopEvidence::KINDS + %w[payment_receipt] }
end
