class Customer < ApplicationRecord
  include TenantScoped
  include TimeWindowable

  LOCATION_STATUSES = %w[confirmed needs_review unlocated].freeze
  LOCATION_STATUS_LABELS = {
    "confirmed" => "Confirmada",
    "needs_review" => "Revisar ubicación",
    "unlocated" => "Sin ubicar"
  }.freeze

  belongs_to :locality
  belongs_to :usual_driver, class_name: "User", optional: true
  has_many :customer_schedules, dependent: :destroy
  has_many :stops, dependent: :restrict_with_error

  accepts_nested_attributes_for :customer_schedules, allow_destroy: true, reject_if: :all_blank

  normalizes :code, with: ->(c) { c.to_s.strip.presence }

  validates :name, presence: true, length: { maximum: 120 }
  validates :street, presence: true, length: { maximum: 140 }
  validates :code, uniqueness: { scope: :company_id }, allow_nil: true
  validates :location_status, inclusion: { in: LOCATION_STATUSES }
  validates :default_packages_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :default_weight_kg, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :latitude, numericality: { in: -90..90 }, allow_nil: true
  validates :longitude, numericality: { in: -180..180 }, allow_nil: true
  validate :validate_coordinates_and_confirmation
  validate :validate_locality_in_company_province
  validate :validate_usual_driver_tenant

  scope :active, -> { where(active: true) }
  scope :located, -> { where.not(latitude: nil, longitude: nil) }
  scope :search, ->(q) {
    return all if q.blank?
    term = "%#{sanitize_sql_like(q.to_s.strip)}%"
    left_joins(:locality).where(
      "customers.name ILIKE :q OR customers.street ILIKE :q OR customers.code ILIKE :q OR localities.name ILIKE :q",
      q: term
    )
  }

  def full_street
    [ street, street_number ].compact_blank.join(" ")
  end

  def full_address
    [ full_street, locality&.label ].compact_blank.join(", ")
  end

  def coordinates
    return nil unless latitude.present? && longitude.present?
    [ latitude.to_f, longitude.to_f ]
  end

  def located?
    latitude.present? && longitude.present?
  end

  # Protege coordenadas confirmadas manualmente contra sobrescritura automática.
  def apply_location!(latitude:, longitude:, status:, manual: false)
    return false if location_manually_confirmed? && !manual

    if latitude.present? && longitude.present?
      update!(
        latitude: latitude,
        longitude: longitude,
        location_status: manual ? "confirmed" : status,
        location_manually_confirmed: manual ? true : false,
        location_confirmed_at: (manual || status == "confirmed") ? Time.current : nil
      )
    else
      update!(
        latitude: nil,
        longitude: nil,
        location_status: "unlocated",
        location_manually_confirmed: false,
        location_confirmed_at: nil
      )
    end
  end

  private

  def validate_coordinates_and_confirmation
    if latitude.present? ^ longitude.present?
      errors.add(:latitude, "y longitud deben completarse juntas")
    end
    if location_manually_confirmed? && (!located? || location_status != "confirmed")
      errors.add(:location_status, "debe estar confirmada con coordenadas válidas")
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
end
