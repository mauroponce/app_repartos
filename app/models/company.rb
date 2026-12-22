class Company < ApplicationRecord
  belongs_to :support_authorized_by, class_name: "User", optional: true
  BUENOS_AIRES_TIME_ZONE = "America/Argentina/Buenos_Aires".freeze

  belongs_to :depot_locality, class_name: "Locality", optional: true

  before_validation :ensure_buenos_aires_time_zone

  has_many :users, dependent: :destroy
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
  has_many :customer_imports, dependent: :destroy
  has_many :incident_causes, dependent: :destroy
  has_many :incidents, dependent: :destroy
  has_many :incident_events, dependent: :destroy
  has_many :delivery_route_events, dependent: :destroy
  has_many :water_container_movements, dependent: :destroy
  has_many :route_reconciliations, dependent: :destroy

  after_create :seed_default_incident_causes!

  validates :name, :province_name, :time_zone, presence: true
  validates :default_departure_time, format: { with: /\A([01]\d|2[0-3]):[0-5]\d\z/, message: "debe tener formato HH:MM" }
  validates :default_service_minutes, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 240 }
  validates :water_price_20l, :water_price_12l, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :water_price_20l, :water_price_12l, presence: true, if: :water_enabled?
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
    return unless persisted? && will_save_change_to_water_enabled? && !water_enabled?
    if stops.where(status: "pending").where("water_planned_20l > 0 OR water_planned_12l > 0").exists?
      errors.add(:water_enabled, "no se puede desactivar mientras haya visitas de agua pendientes")
    end
    if incidents.active_cases.joins(:stop).where("stops.water_planned_20l > stops.water_delivered_20l OR stops.water_planned_12l > stops.water_delivered_12l").exists?
      errors.add(:water_enabled, "no se puede desactivar mientras haya reintentos de agua pendientes")
    end
  end

  def ensure_buenos_aires_time_zone
    self.time_zone = BUENOS_AIRES_TIME_ZONE
  end

  def seed_default_incident_causes!
    IncidentCause.seed_defaults_for!(self)
  end

  def validate_depot_coordinates_pair
    if depot_latitude.present? ^ depot_longitude.present?
      errors.add(:depot_latitude, "y longitud deben indicarse juntas")
    end
  end

  def validate_depot_locality_in_province
    return if depot_locality.blank? || depot_locality.province_name == province_name

    errors.add(:depot_locality, "debe pertenecer a #{province_name}")
  end
end
