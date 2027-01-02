class Company < ApplicationRecord
  has_one_attached :logo
  BUENOS_AIRES_TIME_ZONE = "America/Argentina/Buenos_Aires".freeze
  BUSINESS_TYPES = %w[general_delivery water_delivery].freeze
  DRIVER_OPERATION_MODES = %w[sale_only operation].freeze

  belongs_to :depot_locality, class_name: "Locality", optional: true

  before_validation :ensure_buenos_aires_time_zone
  before_validation :activate_water_delivery, if: :new_record?
  before_validation :sync_water_size_availability

  has_many :commercial_opportunities, dependent: :destroy
  has_many :intelligent_reports, dependent: :destroy
  has_many :customer_container_balances, dependent: :delete_all
  has_many :stop_product_lines, dependent: :delete_all
  has_many :customer_products, dependent: :delete_all
  has_many :products, dependent: :delete_all
  has_many :returnable_container_types, dependent: :destroy
  has_many :users, dependent: :destroy
  has_many :company_contacts, dependent: :restrict_with_error
  has_many :support_cases, dependent: :restrict_with_error
  has_many :support_audit_entries, dependent: :restrict_with_error
  has_many :vehicles, dependent: :destroy
  has_many :driver_absences, dependent: :destroy
  has_many :customers, dependent: :destroy
  has_many :customer_schedules, dependent: :destroy
  has_many :delivery_routes, dependent: :destroy
  has_many :stops, dependent: :destroy
  has_many :deliveries, dependent: :destroy
  has_many :delivery_imports, dependent: :destroy
  has_many :stop_evidences, dependent: :destroy
  has_many :sync_operations, dependent: :destroy
  has_many :stop_resolutions, dependent: :restrict_with_error
  has_many :customer_imports, dependent: :destroy
  has_many :incident_causes, dependent: :destroy
  has_many :incidents, dependent: :destroy
  has_many :incident_events, dependent: :destroy
  has_many :delivery_route_events, dependent: :destroy
  has_many :water_container_movements, dependent: :destroy
  has_many :water_account_entries, dependent: :restrict_with_error
  has_many :water_payments, dependent: :restrict_with_error
  has_many :route_reconciliations, dependent: :destroy
  has_many :route_load_movements, dependent: :restrict_with_error

  after_create :seed_default_incident_causes!
  after_create :seed_historical_catalog!, if: -> { water_delivery? && !water_catalog_only? }
  after_update :sync_historical_catalog!, if: :water_delivery?

  validates :name, :province_name, :time_zone, presence: true
  validates :driver_app_short_name, length: { maximum: 16 }, allow_blank: true
  validates :business_type, inclusion: { in: BUSINESS_TYPES }
  validates :water_catalog_only, inclusion: { in: [ false ] }, unless: :water_delivery?
  validates :dynamic_delivery_enabled, inclusion: { in: [ true ] }, if: :water_catalog_only?
  validates :load_control_mode, inclusion: { in: %w[off informative strict] }
  validates :commercial_min_purchases, numericality: { only_integer: true, in: 4..8 }
  validates :commercial_delay_multiplier, numericality: { in: 1.3..2.5 }
  validates :report_email_frequency, inclusion: { in: %w[daily weekly] }
  validates :report_email_hour, numericality: { only_integer: true, in: 0..23 }
  validate :valid_report_email_settings
  validates :load_control_mode, inclusion: { in: %w[off] }, unless: :water_delivery?
  validates :driver_operation_mode, inclusion: { in: DRIVER_OPERATION_MODES }
  validates :dynamic_delivery_enabled, inclusion: { in: [ false ] }, unless: :water_delivery?
  validates :driver_orders_enabled, :driver_spontaneous_sales_enabled, :driver_independent_collections_enabled,
    :driver_customer_creation_enabled, :driver_customer_recurrence_enabled, :commercial_suggestions_enabled,
    :report_email_enabled,
    inclusion: { in: [ false ] }, unless: :water_delivery?
  validate :business_type_immutable, on: :update
  validate :water_catalog_mode_immutable, on: :update
  validates :default_departure_time, format: { with: /\A([01]\d|2[0-3]):[0-5]\d\z/, message: "debe tener formato HH:MM" }
  validates :default_service_minutes, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 240 }
  validates :water_price_20l, :water_price_12l, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :water_price_20l, :water_price_12l, presence: true, if: -> { water_enabled? && !water_delivery? }
  validates :water_price_20l, presence: true, if: -> { water_delivery? && !water_catalog_only? && water_20l_enabled? }
  validates :water_price_12l, presence: true, if: -> { water_delivery? && !water_catalog_only? && water_12l_enabled? }
  validate :at_least_one_water_size
  validate :pending_water_size_stays_enabled, on: :update
  validates :province_name, inclusion: { in: ->(_) { Locality.provinces_list }, message: "no es una provincia válida" }
  # Alta desde super admin: la empresa nace con su depósito ubicado
  validates :depot_street, :depot_locality, presence: true, on: :onboarding
  validates :depot_latitude, numericality: { in: -90..90 }, allow_nil: true
  validates :depot_longitude, numericality: { in: -180..180 }, allow_nil: true
  validate :validate_depot_coordinates_pair
  validate :validate_depot_locality_in_province
  validate :validate_water_deactivation

  scope :active, -> { where(active: true) }

  def admins
    users.where(role: "admin")
  end

  def valid_report_email_settings
    unless report_email_days.is_a?(Array) && report_email_days.all? { |day| day.is_a?(Integer) && (1..7).cover?(day) }
      errors.add(:report_email_days, "deben ser días de la semana válidos")
    end
    unless report_email_recipients.is_a?(Array) && report_email_recipients.all? { |email| email.is_a?(String) && email.match?(URI::MailTo::EMAIL_REGEXP) }
      errors.add(:report_email_recipients, "deben ser correos válidos")
      return
    end
    return unless report_email_enabled?

    errors.add(:report_email_recipients, "elegí al menos un administrador activo") if report_email_recipients.empty?
    permitted = admins.where(active: true).pluck(:email_address).map(&:downcase)
    errors.add(:report_email_recipients, "sólo pueden ser administradores activos") unless report_email_recipients.all? { |email| permitted.include?(email.downcase) }
    errors.add(:report_email_days, "elegí al menos un día") if report_email_days.empty?
  end

  def water_delivery?
    business_type == "water_delivery"
  end

  def uses_remitos?
    !water_delivery?
  end

  def customer_account_enabled?
    water_delivery?
  end

  def allowed_payment_methods
    water_delivery? ? %w[cash transfer] : Stop::PAYMENT_METHODS.keys
  end

  def water_sizes
    return [] unless water_enabled?

    water_delivery? ? [ (20 if water_20l_enabled?), (12 if water_12l_enabled?) ].compact : [ 20, 12 ]
  end

  def catalog_water_sizes
    return water_sizes unless water_delivery?

    keys = products.current.where(historical_key: Product::HISTORICAL_KEYS).pluck(:historical_key)
    water_sizes.select { |size| keys.include?("water_#{size}l") }
  end

  def drivers
    users.where(role: "driver")
  end

  def active_drivers
    drivers.where(active: true).order(:name)
  end

  def province_localities
    Locality.for_province(province_name)
  end

  # Jurisdicciones donde puede tener clientes: AMBA (CABA + Buenos Aires) o solo su provincia.
  def service_province_names
    Locality::AMBA_PROVINCES.include?(province_name) ? Locality::AMBA_PROVINCES : [ province_name ]
  end

  def service_area_label
    service_province_names.to_sentence(two_words_connector: " y ", last_word_connector: " y ")
  end

  def service_localities
    Locality.where(province_name: service_province_names).order(:name, :department_name)
  end

  def depot_coordinates
    return nil unless depot_latitude.present? && depot_longitude.present?
    [ depot_latitude.to_f, depot_longitude.to_f ]
  end

  def routing_depot_coordinates
    depot_coordinates if depot_location_confirmed?
  end

  def map_center_coordinates
    depot_coordinates ||
      depot_locality&.coordinates ||
      province_localities.where.not(latitude: nil).first&.coordinates ||
      [ -34.6037, -58.3816 ] # CABA / AMBA default fallback
  end

  def depot_full_address
    parts = [ [ depot_street, depot_street_number ].compact_blank.join(" "), depot_locality&.label ].compact_blank
    parts.join(", ")
  end

  def tracking_stream_key(date)
    [ self, "tracking", date.to_date.iso8601 ]
  end

  private

  def validate_water_deactivation
    if water_delivery? && !water_enabled?
      errors.add(:water_enabled, "debe estar activo para reparto de agua")
      return
    end
    return unless persisted? && will_save_change_to_water_enabled? && !water_enabled?
    if stops.where(status: "pending").where("water_planned_20l > 0 OR water_planned_12l > 0").exists?
      errors.add(:water_enabled, "no se puede desactivar mientras haya visitas de agua pendientes")
    end
    if incidents.active_cases.joins(:stop).where("stops.water_planned_20l > stops.water_delivered_20l OR stops.water_planned_12l > stops.water_delivered_12l").exists?
      errors.add(:water_enabled, "no se puede desactivar mientras haya reintentos de agua pendientes")
    end
  end

  def business_type_immutable
    return unless will_save_change_to_business_type?

    errors.add(:business_type, "no se puede cambiar desde la edición de empresa")
  end

  def water_catalog_mode_immutable
    return unless will_save_change_to_water_catalog_only?

    errors.add(:water_catalog_only, "no se puede cambiar desde la edición de empresa")
  end

  def activate_water_delivery
    return unless water_delivery?

    self.water_enabled = true
    self.default_service_minutes = 5 if default_service_minutes == 10
  end

  def at_least_one_water_size
    return unless water_delivery? && !water_catalog_only? && !water_20l_enabled? && !water_12l_enabled?

    errors.add(:base, "Habilitá al menos un formato de bidón")
  end

  def pending_water_size_stays_enabled
    return unless water_delivery? && !water_catalog_only?

    [ 20, 12 ].each do |size|
      next unless public_send("will_save_change_to_water_#{size}l_enabled?") && !public_send("water_#{size}l_enabled?")
      next unless stops.where(status: "pending").where("water_planned_#{size}l > 0").exists?

      errors.add("water_#{size}l_enabled", "no se puede deshabilitar con visitas pendientes")
    end
  end

  def ensure_buenos_aires_time_zone
    self.time_zone = BUENOS_AIRES_TIME_ZONE
  end

  def sync_water_size_availability
    return unless water_delivery? && !water_catalog_only?

    self.water_20l_enabled = water_price_20l.present?
    self.water_12l_enabled = water_price_12l.present?
  end

  def seed_historical_catalog!
    Products::HistoricalCatalog.seed!(self)
  end

  def sync_historical_catalog!
    return unless saved_change_to_water_price_20l? || saved_change_to_water_price_12l? ||
      saved_change_to_water_20l_enabled? || saved_change_to_water_12l_enabled?

    Products::HistoricalCatalog.sync!(self)
  end

  def seed_default_incident_causes!
    IncidentCause.seed_defaults_for!(self)
  end

  def validate_depot_coordinates_pair
    if depot_latitude.present? ^ depot_longitude.present?
      errors.add(:depot_latitude, "y longitud deben indicarse juntas")
    end
    if depot_location_manually_confirmed? && (!depot_location_confirmed? || depot_coordinates.nil?)
      errors.add(:depot_location_manually_confirmed, "requiere un pin ajustado")
    end
  end

  def validate_depot_locality_in_province
    return if depot_locality.blank? || depot_locality.province_name == province_name

    errors.add(:depot_locality, "debe pertenecer a #{province_name}")
  end
end
