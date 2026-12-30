class SyncOperation < ApplicationRecord
  include TenantScoped

  ACTIONS = %w[close_stop confirm_visit reopen_visit postpone_stop cancel_postponement start_route finish_route create_order create_sale collect_payment create_customer create_schedule create_visit replenish_load mark_commercial_opportunity].freeze
  has_many :route_load_movements, dependent: :restrict_with_error
  STATUSES = %w[applied conflict rejected].freeze

  belongs_to :user
  belongs_to :customer, optional: true
  belongs_to :stop, optional: true
  belongs_to :delivery_route, optional: true
  belongs_to :resolved_by, class_name: "User", optional: true
  belongs_to :confirmed_operation, class_name: "SyncOperation", optional: true
  has_many :sync_operation_evidences, dependent: :restrict_with_exception

  validates :operation_id, presence: true, uniqueness: { scope: :company_id }
  validates :action, inclusion: { in: ACTIONS }
  validates :status, inclusion: { in: STATUSES }
end
