class SyncOperationEvidence < ApplicationRecord
  include TenantScoped

  belongs_to :sync_operation
  has_one_attached :file
  validates :evidence_uuid, presence: true, uniqueness: { scope: :company_id }
  validates :kind, inclusion: { in: StopEvidence::KINDS + %w[payment_receipt] }
end
