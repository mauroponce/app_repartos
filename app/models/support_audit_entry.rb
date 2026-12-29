class SupportAuditEntry < ApplicationRecord
  belongs_to :company
  belongs_to :user, optional: true

  validates :actor, inclusion: { in: %w[admin codex system] }
  validates :action, :record_type, presence: true
  before_update { raise ActiveRecord::ReadOnlyRecord, "La auditoría es inmutable" }
  before_destroy { raise ActiveRecord::ReadOnlyRecord, "La auditoría es inmutable" }
end
