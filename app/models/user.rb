class User < ApplicationRecord
  ROLES = %w[super_admin admin driver].freeze
  DRIVER_COLORS = %w[
    #2362d4 #04806e #8544bf #c35614 #c73366
    #147c9e #53632a #384361 #b72832 #6554db
  ].freeze

  has_secure_password

  belongs_to :company, optional: true
  belongs_to :usual_vehicle, class_name: "Vehicle", optional: true
  has_many :sessions, dependent: :destroy
  has_many :driver_absences, foreign_key: :driver_id, dependent: :destroy
  has_many :assigned_delivery_routes, class_name: "DeliveryRoute", foreign_key: :driver_id, dependent: :nullify
  has_many :usual_customers, class_name: "Customer", foreign_key: :usual_driver_id, dependent: :nullify

  normalizes :email_address, with: ->(e) { e.to_s.strip.downcase }

  validates :name, presence: true, length: { maximum: 100 }
  validates :email_address, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :role, inclusion: { in: ROLES }
  validates :company, presence: true, unless: :super_admin?
  validates :color, format: { with: /\A#[0-9a-fA-F]{6}\z/ }
  validate :usual_vehicle_belongs_to_same_company

  scope :active, -> { where(active: true) }
  scope :drivers, -> { where(role: "driver") }
  scope :admins, -> { where(role: "admin") }
  scope :for_company, ->(company) { where(company_id: company.is_a?(Company) ? company.id : company) }

  def super_admin?
    role == "super_admin"
  end

  def admin?
    role == "admin"
  end

  def driver?
    role == "driver"
  end

  def initials
    name.to_s.strip.split(/\s+/).first(2).map { |part| part[0] }.join.upcase
  end

  def absent_on?(date)
    absence_on(date).present?
  end

  def absence_on(date)
    driver_absences.find_by("starts_on <= ? AND ends_on >= ?", date, date)
  end

  def works_on?(date)
    return true if work_schedule.blank?
    day_cfg = work_schedule[date.cwday.to_s]
    day_cfg.present? && day_cfg["enabled"] != false
  end

  def shift_for(date)
    return nil if work_schedule.blank?
    day_cfg = work_schedule[date.cwday.to_s]
    return nil unless day_cfg.present? && day_cfg["enabled"] != false
    day_cfg
  end

  private

  def usual_vehicle_belongs_to_same_company
    return if usual_vehicle.blank? || company_id.blank?
    if usual_vehicle.company_id != company_id
      errors.add(:usual_vehicle, "debe pertenecer a la misma empresa")
    end
  end
end
