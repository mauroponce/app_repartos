class CustomerImportRow < ApplicationRecord
  include TenantScoped

  belongs_to :customer_import
  belongs_to :customer, optional: true
  belongs_to :locality, optional: true

  normalizes :normalized_external_code, with: ->(code) { code.to_s.strip.presence }

  before_validation :normalize_location_status

  validates :row_number, presence: true, uniqueness: { scope: :customer_import_id }
  validates :location_status, inclusion: { in: Customer::LOCATION_STATUSES }
  validates :latitude, numericality: { in: -90..90 }, allow_nil: true
  validates :longitude, numericality: { in: -180..180 }, allow_nil: true
  validates :water_initial_20l, :water_initial_12l, :water_usual_20l, :water_usual_12l,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :water_opening_debt, :water_opening_credit,
    numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :single_water_opening_side
  validate :validate_coordinates_pair
  validate :validate_customer_tenant

  scope :included_rows, -> { where(excluded: false) }
  scope :ordered, -> { order(:row_number) }

  def display_address
    [ [ normalized_street, normalized_street_number ].compact_blank.join(" "), locality&.name ].compact_blank.join(", ")
  end

  def coordinates
    return nil unless latitude.present? && longitude.present?
    [ latitude.to_f, longitude.to_f ]
  end

  private

  def single_water_opening_side
    return unless water_opening_debt.to_d.positive? && water_opening_credit.to_d.positive?

    errors.add(:base, "La apertura no puede tener deuda y saldo a favor a la vez")
  end

  def normalize_location_status
    if latitude.blank? && longitude.blank? && location_status != "unlocated"
      self.location_status = "unlocated"
    end
  end

  def validate_coordinates_pair
    if latitude.present? ^ longitude.present?
      errors.add(:latitude, "y longitud deben completarse juntas")
    end
  end

  def validate_customer_tenant
    if customer && customer.company_id != company_id
      errors.add(:customer, "debe pertenecer a la misma empresa")
    end
  end
end
