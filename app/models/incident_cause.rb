class IncidentCause < ApplicationRecord
  include TenantIntegrity

  GROUPS = { "visit" => "Visita", "goods" => "Mercadería", "route" => "Ruta" }.freeze
  DEFAULTS = {
    "visit" => [ [ "Local cerrado" ], [ "Cliente ausente" ], [ "Dirección incorrecta", false, true ],
      [ "Rechazo del pedido" ], [ "Problema de cobro" ], [ "No se puede ingresar" ], [ "Otro motivo", false, true ] ],
    "goods" => [ [ "Faltante de mercadería" ], [ "Producto dañado" ], [ "Producto equivocado" ],
      [ "Otro problema de mercadería", false, true ] ],
    "route" => [ [ "Avería del vehículo", true ], [ "Demora en el recorrido" ], [ "Calle cortada" ],
      [ "Accidente", true ], [ "Problema de seguridad", true ], [ "Otro problema en ruta", false, true ] ]
  }.freeze

  has_many :incidents, dependent: :restrict_with_error
  before_validation :normalize_name
  validates :group, inclusion: { in: GROUPS.keys }
  validates :priority, inclusion: { in: %w[normal urgent] }
  validates :name, presence: true, length: { maximum: 64 }
  validates :normalized_name, uniqueness: { scope: %i[company_id group] }
  validates :position, numericality: { only_integer: true, greater_than: 0 }
  scope :ordered, -> { order(:group, :position, :id) }
  scope :active, -> { where(active: true) }

  def self.normalize(value)
    I18n.transliterate(value.to_s.strip.gsub(/\s+/, " ")).downcase
  end

  def offline_token
    Rails.application.message_verifier("incident-cause-v4").generate(
      { "company_id" => company_id, "id" => id, "version" => lock_version, "name" => name,
        "group" => group, "priority" => priority, "comment_required" => comment_required? },
      expires_in: 48.hours, purpose: "incident-cause")
  end

  def self.read_offline_token(value)
    Rails.application.message_verifier("incident-cause-v4").verified(value.to_s, purpose: "incident-cause")
  rescue ArgumentError
    nil
  end

  def self.ensure_defaults!(company)
    company.with_lock do
      DEFAULTS.each do |group, rows|
        next if company.incident_causes.where(group: group).exists?
        rows.each_with_index do |(name, urgent, required), index|
          company.incident_causes.create!(group: group, name: name, position: index + 1,
            priority: urgent ? "urgent" : "normal", comment_required: !!required)
        end
      end
    end
  end

  def self.move!(user:, id:, direction:, version:)
    raise WorkflowCommands::Forbidden unless user.active? && user.manages_customers?
    user.company.with_lock do
      cause = user.company.incident_causes.find(id)
      raise WorkflowCommands::Conflict, "La causa cambió; actualizá la lista" unless cause.lock_version.to_s == version.to_s
      candidates = user.company.incident_causes.where(group: cause.group).order(:position, :id).to_a
      index = candidates.index(cause)
      target_index = index + (direction == "up" ? -1 : 1)
      other = candidates[target_index] if direction.in?(%w[up down]) && target_index.between?(0, candidates.length - 1)
      return cause unless other
      temporary = candidates.last.position + 1
      original = cause.position
      cause.update!(position: temporary)
      other.update!(position: original)
      cause.update!(position: other.position_before_last_save)
      cause
    end
  end

  private

  def normalize_name
    self.name = name.to_s.strip.gsub(/\s+/, " ")
    self.normalized_name = self.class.normalize(name)
  end
end
