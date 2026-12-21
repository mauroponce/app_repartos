class Delivery < ApplicationRecord
  include TenantScoped

  belongs_to :customer
  belongs_to :stop
  has_many :delivery_attempts, dependent: :destroy
  has_many :attempted_stops, through: :delivery_attempts, source: :stop
  has_many :delivery_import_rows, dependent: :nullify

  normalizes :external_code, :remito_number, with: ->(value) { value.to_s.strip.presence }
  validates :scheduled_date, presence: true
  validates :external_code, :remito_number, length: { maximum: 120 }
  validates :external_code, presence: true, if: -> { remito_number.blank? }
  validates :external_code, uniqueness: { scope: :company_id }, allow_nil: true
  validates :remito_number, uniqueness: { scope: [ :company_id, :customer_id, :scheduled_date ] }, allow_nil: true
  validates :packages_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :weight_kg, :amount_to_collect, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :window_start, :window_end, format: { with: /\A(?:[01]\d|2[0-3]):[0-5]\d\z/ }, allow_nil: true
  validate :same_company_and_visit
  validate :valid_window_pair
  after_create :record_visit_attempt
  after_update :record_visit_attempt, if: :saved_change_to_stop_id?

  scope :for_date, ->(date) { where(scheduled_date: date) }
  scope :for_visit_date, ->(date) { joins(:stop).where(stops: { scheduled_date: date }) }

  def identity_label
    external_code.presence || "#{customer.external_code || customer.id}/#{scheduled_date}/#{remito_number}"
  end

  def visits_in_order
    attempted_stops.order(:scheduled_date, :id)
  end

  private

  def valid_window_pair
    if window_start.present? != window_end.present? || (window_start.present? && window_end.present? && window_end <= window_start)
      errors.add(:window_end, "debe ser posterior al inicio de la ventana")
    end
  end

  def same_company_and_visit
    errors.add(:customer, "debe pertenecer a la misma empresa") if customer && customer.company_id != company_id
    return unless stop

    if stop.company_id != company_id || stop.customer_id != customer_id ||
        stop.scheduled_date.blank? || scheduled_date.blank? || stop.scheduled_date < scheduled_date
      errors.add(:stop, "debe corresponder a la misma empresa, cliente y fecha original o posterior")
    end
  end

  def record_visit_attempt
    delivery_attempts.find_or_create_by!(company: company, stop: stop)
  end
end
