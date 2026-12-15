class User < ApplicationRecord
  include OperationsUpdates
  has_secure_password validations: false
  generates_token_for :driver_access, expires_in: 48.hours do
    [ password_digest, email_address, status ]
  end
  belongs_to :company
  belongs_to :usual_vehicle, class_name: "Vehicle", optional: true
  has_many :delivery_runs, foreign_key: :driver_id, inverse_of: :driver, dependent: :restrict_with_error
  has_many :driver_work_periods, foreign_key: :driver_id, inverse_of: :driver, dependent: :restrict_with_error
  validates :display_color, format: { with: /\A#[0-9a-fA-F]{6}\z/ }, allow_nil: true
  validate do
    if usual_vehicle && (usual_vehicle.company_id != company_id || !driver?)
      errors.add(:usual_vehicle, "debe pertenecer a un repartidor de esta empresa")
    end
  end
  has_one :driver_location, dependent: :destroy
  has_many :delivery_dispatch_changes, dependent: :restrict_with_error
  has_many :sessions, dependent: :destroy
  has_many :confirmed_visits, class_name: "Visit", foreign_key: :confirmed_by_id, inverse_of: :confirmed_by, dependent: :restrict_with_error
  has_many :driver_sync_operations, dependent: :restrict_with_error

  enum :role, { administrator: "administrator", supervisor: "supervisor", driver: "driver" }, validate: true
  enum :status, { active: "active", inactive: "inactive" }, validate: true
  normalizes :name, with: ->(value) { value.strip }
  normalizes :phone, with: ->(value) { value.strip.presence }
  validates :name, presence: true
  validates :email_address, :password_digest, presence: true, unless: :uncredentialed_driver?
  validate do
    errors.add(:email_address, "es necesaria para habilitar el acceso") if password_digest.present? && email_address.blank?
  end
  validates :name, :email_address, :phone, length: { maximum: 255 }
  validates :email_address, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :password, length: { minimum: 12 }, allow_nil: true
  validates_confirmation_of :password, allow_nil: true

  scope :alphabetical, -> { order(Arel.sql('LOWER(users.name) COLLATE "es-x-icu"'), :id) }
  scope :search, ->(query) {
    pattern = "%#{sanitize_sql_like(query)}%"
    where("users.name ILIKE :q OR email_address ILIKE :q OR phone ILIKE :q", q: pattern)
  }

  after_update :revoke_sessions, if: -> { (saved_change_to_status? && inactive?) || saved_change_to_password_digest? }

  def manages_customers?
    administrator? || supervisor?
  end

  normalizes :email_address, with: ->(e) { e.strip.downcase.presence }

  private

  def uncredentialed_driver?
    driver? && password_digest.blank?
  end

  def revoke_sessions
    sessions.destroy_all
  end
end
