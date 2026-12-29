class SupportCase < ApplicationRecord
  KINDS = %w[incident question improvement training implementation configuration other].freeze
  ORIGINS = %w[whatsapp email call internal codex].freeze
  STATUSES = %w[pending analyzing developing implemented pending_validation resolved closed cancelled].freeze
  PRIORITIES = %w[low normal high urgent].freeze
  SCOPES = %w[company configuration product improvement].freeze
  STATUS_LABELS = { "pending" => "Pendiente", "analyzing" => "En análisis", "developing" => "En desarrollo",
    "implemented" => "Implementado", "pending_validation" => "Pendiente de validación", "resolved" => "Resuelto",
    "closed" => "Cerrado", "cancelled" => "Cancelado" }.freeze
  KIND_LABELS = { "incident" => "Incidente", "question" => "Consulta", "improvement" => "Mejora",
    "training" => "Capacitación", "implementation" => "Implementación", "configuration" => "Configuración",
    "other" => "Otro" }.freeze
  ORIGIN_LABELS = { "whatsapp" => "WhatsApp", "email" => "Email", "call" => "Llamada",
    "internal" => "Interno", "codex" => "Codex" }.freeze
  SCOPE_LABELS = { "company" => "Específico de esta empresa", "configuration" => "Configuración reutilizable",
    "product" => "Error general del producto", "improvement" => "Mejora reutilizable" }.freeze

  belongs_to :company
  belongs_to :company_contact, optional: true
  belongs_to :related_case, class_name: "SupportCase", optional: true
  belongs_to :assignee, class_name: "User", optional: true
  has_many :events, class_name: "SupportCaseEvent", dependent: :restrict_with_error

  validates :title, presence: true, length: { maximum: 200 }
  validates :kind, inclusion: { in: KINDS }
  validates :origin, inclusion: { in: ORIGINS }
  validates :status, inclusion: { in: STATUSES }
  validates :priority, inclusion: { in: PRIORITIES }
  validates :scope, inclusion: { in: SCOPES }
  validate :references_belong_to_company

  private

  def references_belong_to_company
    errors.add(:company_contact, "debe pertenecer a la empresa") if company_contact && company_contact.company_id != company_id
    errors.add(:related_case, "debe pertenecer a la empresa") if related_case && related_case.company_id != company_id
    errors.add(:assignee, "debe ser un superadministrador") if assignee && !assignee.super_admin?
  end
end
