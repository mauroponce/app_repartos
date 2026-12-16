class SyncOperation < ApplicationRecord
  include TenantScoped

  ACTIONS = %w[close_stop start_route finish_route].freeze
  STATUSES = %w[applied conflict rejected].freeze

  belongs_to :user
  belongs_to :stop, optional: true
  belongs_to :delivery_route, optional: true

  validates :operation_id, presence: true, uniqueness: { scope: :company_id }
  validates :action, inclusion: { in: ACTIONS }
  validates :status, inclusion: { in: STATUSES }
end
