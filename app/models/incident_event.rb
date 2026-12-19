class IncidentEvent < ApplicationRecord
  include TenantScoped

  KINDS = %w[reported taken note rescheduled resolved dismissed].freeze

  belongs_to :incident
  belongs_to :actor, class_name: "User", optional: true

  validates :actor_name, :description, :occurred_at, presence: true
  validates :kind, inclusion: { in: KINDS }
end
