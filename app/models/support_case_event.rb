class SupportCaseEvent < ApplicationRecord
  KINDS = %w[original_message internal_note diagnosis decision action code_change test deployment customer_reply customer_validation status_change].freeze
  KIND_LABELS = { "original_message" => "Mensaje original", "internal_note" => "Nota interna", "diagnosis" => "Diagnóstico",
    "decision" => "Decisión", "action" => "Acción realizada", "code_change" => "Cambio de código",
    "test" => "Prueba ejecutada", "deployment" => "Despliegue confirmado", "customer_reply" => "Respuesta al cliente",
    "customer_validation" => "Validación del cliente", "status_change" => "Cambio de estado" }.freeze
  ACTOR_LABELS = { "admin" => "Administrador", "codex" => "Codex", "system" => "Sistema" }.freeze

  belongs_to :support_case
  belongs_to :company
  belongs_to :user, optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :actor, inclusion: { in: %w[admin codex system] }
  validates :content, presence: true
  validate :references_match
  before_update { raise ActiveRecord::ReadOnlyRecord, "Los eventos de soporte son inmutables" }
  before_destroy { raise ActiveRecord::ReadOnlyRecord, "Los eventos de soporte son inmutables" }

  private

  def references_match
    errors.add(:company, "debe coincidir con el caso") if support_case && company_id != support_case.company_id
    errors.add(:user, "debe ser superadministrador") if user && !user.super_admin?
  end
end
