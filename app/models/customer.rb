class Customer < ApplicationRecord
  include OperationsUpdates
  self.skip_time_zone_conversion_for_attributes = %i[usual_preferred_time usual_window_start usual_window_end]
  include RoutingChangeHooks
  belongs_to :company
  has_many :delivery_orders, dependent: :restrict_with_error
  has_many :delivery_schedules, dependent: :restrict_with_error
  has_many :visits, dependent: :restrict_with_error
  attr_accessor :location_confirmed

  before_validation :clear_outdated_location
  before_validation :confirm_form_location
  before_validation :refresh_import_identity

  enum :status, { active: "active", inactive: "inactive" }, validate: true
  normalizes :name, :contact, :address, :city, with: ->(value) { value.strip }
  normalizes :phone, :external_code, with: ->(value) { value.strip.presence }
  normalizes :email, with: ->(value) { value.strip.downcase.presence }

  validates :name, :address, :city, presence: true
  validates :external_code, length: { maximum: 255 }, uniqueness: { scope: :company_id }, allow_nil: true
  validates :name, length: { maximum: 90 }
  validates :contact, :phone, :email, :address, :city, length: { maximum: 255 }
  validates :notes, length: { maximum: 4000 }
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :latitude, numericality: { greater_than_or_equal_to: -90, less_than_or_equal_to: 90 }, allow_nil: true
  validates :longitude, numericality: { greater_than_or_equal_to: -180, less_than_or_equal_to: 180 }, allow_nil: true
  validates :latitude, presence: true, if: -> { longitude.present? }
  validates :longitude, presence: true, if: -> { latitude.present? }
  validate :valid_receiving_hours

  def located?
    latitude.present? && longitude.present?
  end

  def routing_location?
    located? && location_verification.in?(%w[legacy reliable manual]) &&
      (location_verification == "legacy" || Geocoding::ProvinceBoundary.contains?(company.province, latitude, longitude))
  end

  scope :alphabetical, -> { order(Arel.sql('LOWER(customers.name) COLLATE "es-x-icu"'), :id) }
  scope :search, ->(query) {
    pattern = "%#{sanitize_sql_like(query)}%"
    where("customers.name ILIKE :q OR customers.external_code ILIKE :q OR customers.address ILIKE :q OR customers.city ILIKE :q OR customers.phone ILIKE :q OR customers.contact ILIKE :q", q: pattern)
  }

  private

  def valid_receiving_hours
    if usual_preferred_time && (usual_window_start || usual_window_end)
      errors.add(:usual_preferred_time, "elegí preferencia o ventana obligatoria")
    end
    if usual_window_start.present? != usual_window_end.present? || (usual_window_start && usual_window_end && usual_window_end <= usual_window_start)
      errors.add(:usual_window_end, "requiere una ventana completa con fin posterior al inicio")
    end
  end

  def refresh_import_identity
    self.import_identity_key = [ name, address, city ].map { |value| Geocoding::Address.fold(value) }.join("|")
  end

  def confirm_form_location
    return unless validation_context == :geocoded
    if !located?
      self.location_verification = "pending"
    elsif ActiveModel::Type::Boolean.new.cast(location_confirmed)
      self.location_verification = "manual"
    elsif new_record?
      self.latitude = nil
      self.longitude = nil
      self.location_verification = "pending"
    end
  end

  def clear_outdated_location
    return unless persisted? && (will_save_change_to_address? || will_save_change_to_city?)
    self.geocoding_review = {}
    self.geocoding_requested_at = nil
    self.geocoding_checked_at = nil
    self.geocoding_precision = nil
    return if ActiveModel::Type::Boolean.new.cast(location_confirmed)

    self.latitude = nil
    self.longitude = nil
    self.location_verification = "pending"
  end
end
