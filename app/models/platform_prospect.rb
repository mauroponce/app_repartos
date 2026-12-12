class PlatformProspect < ApplicationRecord
  STATUSES = %w[new researching qualified contacted replied interested demo_scheduled demo_done pilot proposal won lost discarded].freeze
  STATUS_LABELS = %w[Nuevo Investigando Calificado Contactado Respondió Interesado Demo\ agendada Demo\ realizada En\ piloto Propuesta\ enviada Ganado Perdido Descartado].freeze
  PRIORITIES = %w[low normal high].freeze
  FLEETS = %w[own outsourced mixed].freeze
  CURRENCIES = %w[ARS USD].freeze
  PERMISSIONS = %w[authorized requested denied].freeze
  COMMUNICATION_CHANNELS = %w[any email whatsapp phone none].freeze
  CLOSED = %w[won lost discarded].freeze
  SOCIAL_HOSTS = %w[linkedin.com instagram.com facebook.com linktr.ee].freeze

  belongs_to :company, optional: true
  has_many :activities, class_name: "PlatformProspectActivity", dependent: :destroy
  attr_accessor :actor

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
  validates :email, :public_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :vehicle_count, :daily_deliveries, :admin_count, :driver_count, :planning_minutes, :bounced_emails,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :proposed_monthly_price, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :contracted_monthly_price, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :company_id, uniqueness: true, allow_nil: true
  validate :price_requires_currency
  validate :permission_requires_source
  validate :status_change_requires_actor, if: -> { persisted? && will_save_change_to_status? }

  scope :open, -> { where.not(status: CLOSED) }

  def status_label = STATUS_LABELS[STATUSES.index(status)] || status
  def score_details = PlatformProspectScoring.new(self)
  def contact_allowed?(channel)
    return false if do_not_contact? || unsubscribed_on || !contact_permission.in?(%w[authorized requested])
    return false if communication_preferences == "none"
    return false if communication_preferences.present? && communication_preferences != "any" && communication_preferences != channel.to_s
    return false if channel.to_s == "email" && bounced_emails.positive?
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
    self.cuit = cuit.to_s.gsub(/\D/, "").presence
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

  def record_status_change
    return unless actor
    activities.create!(platform_admin: actor, kind: "status_change", occurred_at: Time.current,
      description: "Estado: #{self.class::STATUS_LABELS[self.class::STATUSES.index(status_before_last_save)]} → #{status_label}",
      from_status: status_before_last_save, to_status: status)
  end
end
