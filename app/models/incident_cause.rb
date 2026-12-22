class IncidentCause < ApplicationRecord
  include TenantScoped

  CATEGORIES = %w[visit goods route].freeze
  CATEGORY_LABELS = {
    "visit" => "Visita",
    "goods" => "Mercadería",
    "route" => "Ruta"
  }.freeze
  CATEGORY_ICONS = {
    "visit" => "MapPin",
    "goods" => "Package",
    "route" => "Truck"
  }.freeze

  DEFAULT_CAUSES = [
    [ "closed", "Local cerrado", "visit", false, false ],
    [ "absent", "Cliente ausente", "visit", false, false ],
    [ "address", "Dirección incorrecta", "visit", false, true ],
    [ "reject", "Rechazo del pedido", "visit", false, false ],
    [ "pay", "Problema de cobro", "visit", false, false ],
    [ "access", "No se puede ingresar", "visit", false, false ],
    [ "other", "Otro motivo", "visit", false, true ],
    [ "short", "Faltante de mercadería", "goods", false, false ],
    [ "damage", "Producto dañado", "goods", false, false ],
    [ "wrong", "Producto equivocado", "goods", false, false ],
    [ "other_goods", "Otro problema de mercadería", "goods", false, true ],
    [ "vehicle", "Avería del vehículo", "route", true, false ],
    [ "delay", "Demora en el recorrido", "route", false, false ],
    [ "traffic", "Calle cortada", "route", false, false ],
    [ "accident", "Accidente", "route", true, false ],
    [ "security", "Problema de seguridad", "route", true, false ],
    [ "other_route", "Otro problema en ruta", "route", false, true ]
  ].freeze
  WATER_DEFAULT_CAUSES = [
    [ "absent", "Cliente ausente", "visit", false, false ],
    [ "address", "Domicilio incorrecto", "visit", false, true ],
    [ "access", "No se puede ingresar", "visit", false, false ],
    [ "reject", "Rechaza la compra", "visit", false, false ],
    [ "pay", "Problema de cobro", "visit", false, true ],
    [ "other", "Otro motivo de visita", "visit", false, true ],
    [ "short", "Faltaron bidones", "goods", false, false ],
    [ "damage", "Bidón dañado", "goods", false, false ],
    [ "vehicle", "Avería del vehículo", "route", true, false ],
    [ "delay", "Demora en el recorrido", "route", false, false ],
    [ "traffic", "Calle cortada", "route", false, false ],
    [ "other_route", "Otro problema en ruta", "route", false, true ]
  ].freeze

  has_many :incidents, dependent: :nullify

  normalizes :name, with: ->(n) { n.to_s.strip.squeeze(" ") }

  validates :name, presence: true, length: { maximum: 80 },
            uniqueness: { scope: [ :company_id, :category ], case_sensitive: false, message: "ya existe dentro de este grupo" }
  validates :category, inclusion: { in: CATEGORIES }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(:position, :id) }
  scope :for_category, ->(cat) { where(category: cat) }

  def self.seed_defaults_for!(company)
    return if company.incident_causes.exists?

    positions = Hash.new(0)
    now = Time.current
    defaults = company.water_delivery? ? WATER_DEFAULT_CAUSES : DEFAULT_CAUSES
    rows = defaults.map do |code, name, category, urgent, requires_notes|
      pos = positions[category]
      positions[category] += 1
      {
        company_id: company.id,
        code: code,
        name: name,
        category: category,
        position: pos,
        default_urgent: urgent,
        requires_notes: requires_notes,
        active: true,
        created_at: now,
        updated_at: now
      }
    end
    insert_all!(rows)
  end

  def category_label
    CATEGORY_LABELS[category] || category
  end
end
