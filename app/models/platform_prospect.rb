class PlatformProspect < ApplicationRecord
  STATUSES = %w[new researching qualified contacted replied interested demo_scheduled demo_done pilot proposal won lost discarded].freeze
  STATUS_LABELS = %w[Nuevo Investigando Calificado Contactado Respondió Interesado Demo\ agendada Demo\ realizada En\ piloto Propuesta\ enviada Ganado Perdido Descartado].freeze
  PRIORITIES = %w[low normal high].freeze
  FLEETS = %w[own outsourced mixed].freeze
  CURRENCIES = %w[ARS USD].freeze
  PERMISSIONS = %w[authorized requested denied].freeze
  COMMUNICATION_CHANNELS = %w[any email whatsapp phone none].freeze
  CLOSED = %w[won lost discarded].freeze
  STATUS_PROGRESS = %w[new researching qualified contacted replied interested demo_scheduled demo_done pilot proposal].freeze
  ACTIVITY_STATUSES = { "email_received" => "replied", "demo" => "demo_done", "pilot" => "pilot", "proposal" => "proposal" }.freeze
  SOCIAL_HOSTS = %w[linkedin.com instagram.com facebook.com linktr.ee].freeze

  belongs_to :company, optional: true
  has_many :activities, class_name: "PlatformProspectActivity", dependent: :destroy
  attr_accessor :actor
  attr_accessor :commercial_change

  before_validation :prepare_identity
  before_validation :calculate_score
  after_update :record_status_change, if: :saved_change_to_status?

  validates :name, presence: true, length: { maximum: 255 }
  validates :status, inclusion: { in: STATUSES }
  validates :priority, inclusion: { in: PRIORITIES }
  validates :fleet_type, inclusion: { in: FLEETS }, allow_blank: true
  validates :currency, inclusion: { in: CURRENCIES }, allow_blank: true
  validates :contracted_currency, inclusion: { in: CURRENCIES }, allow_blank: true
  validates :contact_permission, inclusion: { in: PERMISSIONS }, allow_blank: true
  validates :communication_preferences, inclusion: { in: COMMUNICATION_CHANNELS }, allow_blank: true
  validates :cuit, format: { with: /\A\d{11}\z/ }, allow_blank: true
  validates :cuit, uniqueness: { message: "ya pertenece a otro prospecto" }, allow_blank: true
  validates :email, :public_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :vehicle_count, :daily_deliveries, :admin_count, :driver_count, :planning_minutes, :bounced_emails,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :proposed_monthly_price, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :contracted_monthly_price, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :company_id, uniqueness: true, allow_nil: true
  validate :price_requires_currency
  validate :permission_requires_source
  validate :status_change_requires_actor, if: -> { persisted? && will_save_change_to_status? }
  validate :commercial_state_consistent

  scope :open, -> { where.not(status: CLOSED) }
  scope :active_contracts, ->(on = Date.current) {
    where.not(company_id: nil).where.not(contracted_monthly_price: nil).where.not(contracted_on: nil)
      .where(confirmed_sale: true, status: "won", contracted_currency: CURRENCIES)
      .where("contracted_monthly_price > 0")
      .where("contracted_on <= ? AND (cancelled_on IS NULL OR cancelled_on > ?)", on, on)
  }

  def status_after_activity(kind, occurred_at)
    candidate = ACTIVITY_STATUSES[kind]
    return unless candidate && STATUS_PROGRESS.include?(status)
    return if last_interaction_at && occurred_at < last_interaction_at
    return unless STATUS_PROGRESS.index(candidate) > STATUS_PROGRESS.index(status)
    candidate
  end

  def active_contract?(on = Date.current)
    company_id.present? && confirmed_sale? && status == "won" && contracted_on.present? &&
      contracted_on <= on && contracted_monthly_price&.positive? && contracted_currency.in?(CURRENCIES) &&
      (cancelled_on.nil? || cancelled_on > on)
  end

  def commercial_label(on = Date.current)
    return "Prospecto" unless company_id
    return status == "pilot" ? "En piloto" : "Empresa de prueba" unless confirmed_sale?
    return "Cliente cancelado" if cancelled_on && cancelled_on <= on
    return "Contratación programada" if contracted_on && contracted_on > on
    active_contract?(on) ? "Cliente pago activo" : "Contratación sin datos suficientes"
  end

  def status_label = STATUS_LABELS[STATUSES.index(status)] || status
  def score_details = PlatformProspectScoring.new(self)
  def contact_allowed?(channel)
    return false if archived? || do_not_contact? || unsubscribed_on || !contact_permission.in?(%w[authorized requested])
    return false if permission_source.blank? || permission_on.blank? || permission_on > Date.current
    return false if communication_preferences == "none"
    return false if communication_preferences.present? && communication_preferences != "any" && communication_preferences != channel.to_s
    return false if channel.to_s == "email" && bounced_emails.positive?
    return false if channel.to_s == "email" && email.blank?
    return false if channel.to_s == "whatsapp" && whatsapp.blank?
    true
  end

  def self.normalize_name(value)
    I18n.transliterate(value.to_s).downcase.gsub(/[^a-z0-9]+/, " ").strip
  end

  def self.corporate_domain_for(website)
    value = website.to_s.strip
    return if value.blank?
    uri = URI.parse(value.match?(%r{\Ahttps?://}i) ? value : "https://#{value}")
    host = uri.host.to_s.downcase.delete_prefix("www.")
    return unless uri.path.blank? || uri.path == "/"
    return if uri.query.present?
    return if host.blank? || SOCIAL_HOSTS.any? { |domain| host == domain || host.end_with?(".#{domain}") }
    return if host.include?("google.") || host.include?("docs.") || host.include?("drive.")
    host
  rescue URI::InvalidURIError
    nil
  end

  private

  def prepare_identity
    self.name = name.to_s.strip
    self.normalized_name = self.class.normalize_name(name)
    self.cuit = cuit.to_s.gsub(/[\s-]/, "").presence
    self.email = email.to_s.strip.downcase.presence
    self.corporate_domain = self.class.corporate_domain_for(website)
  end

  def calculate_score
    calculation = score_details
    self.score = calculation.score
    self.known_criteria = calculation.known_criteria
  end

  def price_requires_currency
    errors.add(:currency, "es obligatoria cuando hay un precio propuesto") if proposed_monthly_price.present? && currency.blank?
    errors.add(:contracted_currency, "es obligatoria cuando hay un precio contratado") if contracted_monthly_price.present? && contracted_currency.blank?
  end

  def permission_requires_source
    return unless contact_permission.in?(%w[authorized requested])
    errors.add(:permission_source, "es obligatorio para registrar autorización o solicitud") if permission_source.blank?
    errors.add(:permission_on, "es obligatoria para registrar autorización o solicitud") if permission_on.blank?
  end

  def status_change_requires_actor
    errors.add(:base, "El cambio de estado requiere un administrador de plataforma.") unless actor.is_a?(PlatformAdmin)
  end

  def commercial_state_consistent
    if will_save_change_to_status? && status == "won" && (commercial_change != :confirm || !confirmed_sale?)
      errors.add(:status, "Ganado requiere confirmar una contratación")
    end
    if persisted? && status_in_database.in?(%w[lost discarded]) && will_save_change_to_status? && !commercial_change
      errors.add(:status, "un estado cerrado requiere una reapertura explícita")
    end
    if persisted? && status_in_database == "won" && will_save_change_to_status?
      errors.add(:status, "una contratación confirmada no cambia desde el estado general")
    end
    if persisted? && (will_save_change_to_confirmed_sale? || will_save_change_to_contracted_monthly_price? ||
        will_save_change_to_contracted_currency? || will_save_change_to_contracted_on? ||
        will_save_change_to_cancelled_on?) && !commercial_change
      errors.add(:base, "La contratación se modifica desde una acción comercial explícita.")
    end
    if confirmed_sale? && commercial_change == :confirm
      errors.add(:company, "es obligatoria para confirmar la contratación") if company_id.blank?
      errors.add(:contracted_monthly_price, "debe ser mayor que cero") unless contracted_monthly_price&.positive?
      errors.add(:contracted_currency, "es obligatoria") if contracted_currency.blank?
      errors.add(:contracted_on, "es obligatoria") if contracted_on.blank?
    end
    if commercial_change == :correct_price
      errors.add(:contracted_monthly_price, "debe ser mayor que cero") unless contracted_monthly_price&.positive?
      errors.add(:contracted_currency, "es obligatoria") if contracted_currency.blank?
    end
  end

  def record_status_change
    return unless actor
    activities.create!(platform_admin: actor, kind: "status_change", occurred_at: Time.current,
      description: "Estado: #{self.class::STATUS_LABELS[self.class::STATUSES.index(status_before_last_save)]} → #{status_label}",
      from_status: status_before_last_save, to_status: status)
  end
end
