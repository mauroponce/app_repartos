class DeliverySchedule < ApplicationRecord
  include RoutingChangeHooks
  include TenantIntegrity
  # Recurring times are local wall-clock values, independent of UTC offsets.
  self.skip_time_zone_conversion_for_attributes = %i[preferred_time window_start window_end]
  WEEKDAYS = { 1 => "Lunes", 2 => "Martes", 3 => "Miércoles", 4 => "Jueves", 5 => "Viernes", 6 => "Sábado", 7 => "Domingo" }.freeze
  belongs_to :customer
  belongs_to :driver_profile, optional: true
  has_many :delivery_schedule_items, -> { order(:position, :id) }, inverse_of: :delivery_schedule, dependent: :destroy
  has_many :delivery_orders, dependent: :restrict_with_error
  has_many :visits, dependent: :restrict_with_error
  has_many :delivery_schedule_exceptions, dependent: :restrict_with_error
  accepts_nested_attributes_for :delivery_schedule_items, allow_destroy: true
  before_validation :infer_legacy_time_preference

  validates :weekday, numericality: { only_integer: true }
  validates :weekday, inclusion: { in: WEEKDAYS.keys }
  validates :starts_on, presence: true
  validates :active, inclusion: { in: [ true, false ] }
  validate :coherent_dates_and_times
  validate -> { same_company(:customer) }
  validate -> { same_company(:driver_profile) }
  validates :operation_kind, inclusion: { in: %w[visita_semanal pedido_semanal] }
  validates :time_preference, inclusion: { in: %w[none morning afternoon preferred window] }
  validates :visit_order, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :package_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validate :visit_has_no_merchandise
  validate :protect_finished, on: :update

  scope :active, -> { where(active: true, retired: false, finished_at: nil) }
  scope :current_weekdays, -> { where(retired: false) }
  scope :applicable_on, ->(date) {
    active.where(weekday: date.cwday).where("starts_on <= ? AND (ends_on IS NULL OR ends_on >= ?)", date, date)
  }

  private

  def infer_legacy_time_preference
    return unless time_preference == "none"
    self.time_preference = window_start.present? ? "window" : "preferred" if window_start.present? || preferred_time.present?
  end

  def protect_finished
    errors.add(:base, "La programación finalizada conserva su estado") if finished_at_in_database && (has_changes_to_save? || delivery_schedule_items.any?(&:changed_for_autosave?))
  end

  def visit_has_no_merchandise
    if operation_kind == "visita_semanal" && delivery_schedule_items.any? { |item| !item.marked_for_destruction? }
      errors.add(:delivery_schedule_items, "una visita semanal no lleva mercadería")
    end
  end

  def coherent_dates_and_times
    errors.add(:ends_on, "no puede ser anterior al inicio") if starts_on && ends_on && ends_on < starts_on
    if time_preference.in?(%w[morning afternoon none]) && (preferred_time || window_start || window_end)
      errors.add(:time_preference, "no puede combinarse con un horario fijo")
    end
    errors.add(:preferred_time, "completá la hora preferida") if time_preference == "preferred" && preferred_time.nil?
    errors.add(:window_end, "completá la franja de recepción") if time_preference == "window" && (!window_start || !window_end)
    if window_start || window_end
      errors.add(:preferred_time, "elegí horario puntual o franja horaria") if preferred_time
      errors.add(:window_end, "requiere una franja completa con fin posterior al inicio") unless window_start && window_end && window_end > window_start
    end
  end
end
