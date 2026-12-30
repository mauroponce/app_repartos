class CustomerSchedule < ApplicationRecord
  include TenantScoped
  include TimeWindowable

  WEEKDAYS = {
    1 => "Lunes",
    2 => "Martes",
    3 => "Miércoles",
    4 => "Jueves",
    5 => "Viernes",
    6 => "Sábado",
    7 => "Domingo"
  }.freeze

  WEEKDAY_SHORT = {
    1 => "Lun", 2 => "Mar", 3 => "Mié", 4 => "Jue", 5 => "Vie", 6 => "Sáb", 7 => "Dom"
  }.freeze

  INTERVALS = {
    1 => "Semanal",
    2 => "Quincenal"
  }.freeze

  belongs_to :customer
  belongs_to :usual_driver, class_name: "User", optional: true
  has_many :stops, dependent: :nullify

  before_validation :default_starts_on, on: :create

  validates :weekday, inclusion: { in: 1..7 }
  validates :interval_weeks, inclusion: { in: [ 1, 2 ] }
  validates :starts_on, presence: true
  validates :usual_order, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :ends_on_after_starts_on
  validate :usual_driver_in_company
  validate :customer_in_company

  scope :active, -> { where(active: true) }
  scope :for_weekday, ->(cwday) { where(weekday: cwday) }

  def occurs_on?(date)
    return false unless active?
    return false unless date.cwday == weekday
    return false if date < starts_on
    return false if ends_on.present? && date > ends_on
    return true if interval_weeks == 1

    # Paridad quincenal calculada desde la semana ISO de starts_on
    anchor_monday = starts_on - (starts_on.cwday - 1)
    target_monday = date - (date.cwday - 1)
    weeks_diff = ((target_monday - anchor_monday).to_i / 7)
    (weeks_diff % interval_weeks).zero?
  end

  def next_visit_on(from: Date.current)
    start = [ from, starts_on ].max
    (0..13).map { |offset| start + offset.days }.find { |date| occurs_on?(date) }
  end

  def effective_usual_driver
    usual_driver || customer.usual_driver
  end

  def effective_time_window_mode
    time_window_mode.presence || customer.time_window_mode
  end

  def effective_preferred_time
    time_window_mode.present? ? preferred_time : customer.preferred_time
  end

  def effective_window_start
    time_window_mode.present? ? window_start : customer.window_start
  end

  def effective_window_end
    time_window_mode.present? ? window_end : customer.window_end
  end

  def label
    freq = interval_weeks == 2 ? " (quincenal)" : ""
    "#{WEEKDAY_SHORT[weekday]}#{freq}"
  end

  def label_with_time
    "#{label} · #{effective_schedule_time_label}"
  end

  def effective_schedule_time_label
    case effective_time_window_mode.presence || "any"
    when "any" then "En cualquier horario"
    when "morning" then "Mañana"
    when "afternoon" then "Tarde"
    when "preferred"
      t = effective_preferred_time
      t ? "Pref. #{t.strftime('%H:%M')}" : "Hora preferida"
    when "window"
      ws = effective_window_start
      we = effective_window_end
      ws && we ? "#{ws.strftime('%H:%M')}–#{we.strftime('%H:%M')}" : "Franja horaria"
    end
  end

  private

  def customer_in_company
    errors.add(:customer, "debe pertenecer a la empresa") if customer && customer.company_id != company_id
  end

  def usual_driver_in_company
    if usual_driver && (usual_driver.company_id != company_id || usual_driver.role != "driver")
      errors.add(:usual_driver, "debe ser un repartidor de la empresa")
    end
  end

  def default_starts_on
    self.starts_on ||= Date.current
  end

  def ends_on_after_starts_on
    if starts_on.present? && ends_on.present? && ends_on < starts_on
      errors.add(:ends_on, "debe ser posterior a la fecha de inicio")
    end
  end
end
