class Customer < ApplicationRecord
  include TenantScoped
  include TimeWindowable

  attr_accessor :location_confirmed_for_address

  LOCATION_STATUSES = %w[confirmed needs_review unlocated].freeze
  LOCATION_PRECISIONS = %w[house_number street area manual].freeze
  LOCATION_STATUS_LABELS = {
    "confirmed" => "Confirmada",
    "needs_review" => "Ubicación aproximada",
    "unlocated" => "Sin ubicar"
  }.freeze

  belongs_to :locality
  belongs_to :created_by, class_name: "User", optional: true
  belongs_to :usual_driver, class_name: "User", optional: true
  has_many :customer_container_balances, dependent: :destroy
  has_many :customer_products, dependent: :destroy
  has_many :customer_schedules, dependent: :destroy
  has_many :stops, dependent: :restrict_with_error
  has_many :deliveries, dependent: :restrict_with_error
  has_many :water_container_movements, dependent: :restrict_with_error
  has_many :water_account_entries, dependent: :restrict_with_error
  has_many :water_payments, dependent: :restrict_with_error
  has_many :commercial_opportunities, dependent: :destroy

  accepts_nested_attributes_for :customer_schedules, allow_destroy: true, reject_if: :all_blank

  validates :name, length: { maximum: 120 }
  validates :name, presence: true, unless: -> { company&.water_delivery? }
  normalizes :external_code, with: ->(code) { code.to_s.strip.presence }
  normalizes :location_precision, with: ->(precision) { precision.presence }
  validates :external_code, uniqueness: { scope: :company_id }, allow_nil: true
  validates :street, presence: true, length: { maximum: 140 }
  validates :container_note, length: { maximum: 500 }
  validates :location_status, inclusion: { in: LOCATION_STATUSES }
  validates :location_precision, inclusion: { in: LOCATION_PRECISIONS }, allow_nil: true
  validates :default_packages_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :default_weight_kg, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :water_usual_20l, :water_usual_12l, :water_balance_20l, :water_balance_12l,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :latitude, numericality: { in: -90..90 }, allow_nil: true
  validates :longitude, numericality: { in: -180..180 }, allow_nil: true
  validate :validate_coordinates_and_confirmation
  validate :validate_locality_in_company_province
  validate :validate_usual_driver_tenant
  validate :validate_creator_tenant
  validate :validate_water_usual_sizes
  before_validation :invalidate_changed_address
  before_validation :normalize_blank_water_name
  after_save { self.location_confirmed_for_address = false }
  after_save :sync_legacy_water_quantities, if: -> { company&.water_delivery? }

  scope :active, -> { where(active: true) }
  scope :located, -> { where.not(latitude: nil, longitude: nil) }
  scope :search, ->(q) {
    return all if q.blank?
    term = "%#{sanitize_sql_like(q.to_s.strip)}%"
    left_joins(:locality).where(
      "customers.name ILIKE :q OR customers.external_code ILIKE :q OR customers.phone ILIKE :q OR CONCAT_WS(' ', customers.street, customers.street_number) ILIKE :q OR CONCAT_WS(', ', CONCAT_WS(' ', customers.street, customers.street_number), localities.name) ILIKE :q OR localities.name ILIKE :q",
      q: term
    )
  }

  def full_street
    [ street, street_number ].compact_blank.join(" ")
  end

  def display_name
    name.presence || full_address
  end

  def full_address
    [ full_street, locality&.label ].compact_blank.join(", ")
  end

  def coordinates
    return nil unless located?
    [ latitude.to_f, longitude.to_f ]
  end

  def located?
    return false unless latitude.present? && longitude.present?
    return true unless company&.water_delivery?

    latitude.between?(-90, 90) && longitude.between?(-180, 180)
  end

  def navigation_coordinates?
    located? && location_status == "confirmed" && (location_precision.nil? || %w[manual house_number].include?(location_precision))
  end

  def water_account_balance
    water_account_entries.sum(:amount)
  end

  def water_pending_transfers
    water_payments.where(method: "transfer", status: "pending").sum(:amount)
  end

  def water_projected_balance
    water_account_balance - water_pending_transfers
  end

  # Protege coordenadas confirmadas manualmente contra sobrescritura automática.
  def apply_location!(latitude:, longitude:, status:, manual: false, precision: nil)
    return false if location_manually_confirmed? && !manual

    if latitude.present? && longitude.present?
      update!(
        latitude: latitude,
        longitude: longitude,
        location_status: manual ? "confirmed" : status,
        location_precision: manual ? "manual" : precision,
        location_manually_confirmed: manual ? true : false,
        location_confirmed_at: (manual || status == "confirmed") ? Time.current : nil
      )
    else
      update!(
        latitude: nil,
        longitude: nil,
        location_status: "unlocated",
        location_precision: nil,
        location_manually_confirmed: false,
        location_confirmed_at: nil
      )
    end
  end

  private

  def sync_legacy_water_quantities
    CustomerProducts::LegacyQuantities.sync!(self)
  end

  def normalize_blank_water_name
    self.name = "" if company&.water_delivery? && name.nil?
  end

  def invalidate_changed_address
    return if new_record? || !(will_save_change_to_street? || will_save_change_to_street_number? || will_save_change_to_locality_id?)
    return if latitude.present? && longitude.present? && (location_confirmed_for_address || will_save_change_to_latitude? || will_save_change_to_longitude?)
    return unless latitude.present? || longitude.present?

    self.latitude = nil
    self.longitude = nil
    self.location_status = "unlocated"
    self.location_precision = nil
    self.location_manually_confirmed = false
    self.location_confirmed_at = nil
  end

  def validate_coordinates_and_confirmation
    if latitude.present? ^ longitude.present?
      errors.add(:latitude, "y longitud deben completarse juntas")
    end
    if location_manually_confirmed? && (!located? || location_status != "confirmed")
      errors.add(:location_status, "debe estar confirmada con coordenadas válidas")
    end
    if location_precision == "manual" && !location_manually_confirmed?
      errors.add(:location_precision, "requiere confirmar el pin en el mapa")
    end
    if location_status == "confirmed" && %w[street area].include?(location_precision)
      errors.add(:location_precision, "no permite confirmar una ubicación aproximada")
    end
  end

  def validate_locality_in_company_province
    return if locality.blank? || company.blank?
    unless company.service_province_names.include?(locality.province_name)
      errors.add(:locality, "debe pertenecer a #{company.service_area_label}")
    end
  end

  def validate_usual_driver_tenant
    return if usual_driver.blank? || company_id.blank?
    if usual_driver.company_id != company_id
      errors.add(:usual_driver, "debe pertenecer a la misma empresa")
    end
  end

  def validate_creator_tenant
    errors.add(:created_by, "debe pertenecer a la misma empresa") if created_by && created_by.company_id != company_id
  end

  def validate_water_usual_sizes
    return unless company&.water_delivery?

    [ 20, 12 ].each do |size|
      column = "water_usual_#{size}l"
      if !company.water_sizes.include?(size) && will_save_change_to_attribute?(column) && public_send(column).to_i.positive?
        errors.add(column, "requiere habilitar el formato en Configuración")
      end
    end
  end
end
