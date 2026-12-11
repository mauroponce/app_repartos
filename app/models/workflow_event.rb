class WorkflowEvent < ApplicationRecord
  include TenantIntegrity
  include ImmutableRecord
  belongs_to :user, optional: true
  belongs_to :incident, optional: true
  belongs_to :workflow_task, optional: true
  validates :action, presence: true
  validates :message, length: { maximum: 4000 }
  validate -> { %i[user incident workflow_task].each { |key| same_company(key) } }
end
