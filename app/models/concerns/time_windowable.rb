module TimeWindowable
  extend ActiveSupport::Concern

  TIME_WINDOW_MODES = %w[any morning afternoon preferred window].freeze

  TIME_WINDOW_LABELS = {
    "any" => "En cualquier horario",
    "morning" => "Por la mañana",
    "afternoon" => "Por la tarde",
    "preferred" => "Hora preferida",
    "window" => "Entre dos horarios"
  }.freeze
  FORM_TIME_WINDOW_LABELS = TIME_WINDOW_LABELS.except("window").freeze
  PREFERRED_TIME_OPTIONS = (12..44).map { |slot| minutes = slot * 30; format("%02d:%02d", minutes / 60, minutes % 60) }.freeze

  included do
    validates :time_window_mode, inclusion: { in: TIME_WINDOW_MODES }, allow_nil: true
    validate :validate_time_window_consistency
  end

  def effective_time_window_label
    mode = time_window_mode.presence || "any"
    case mode
    when "any" then "En cualquier horario"
    when "morning" then "Mañana"
    when "afternoon" then "Tarde"
    when "preferred" then preferred_time ? "Pref. #{preferred_time.strftime('%H:%M')}" : "Hora preferida"
    when "window"
      if window_start && window_end
        "#{window_start.strftime('%H:%M')}–#{window_end.strftime('%H:%M')}"
      else
        "Franja horaria"
      end
    end
  end

  private

  def validate_time_window_consistency
    if window_start.present? || window_end.present? || time_window_mode == "window"
      if window_start.blank? || window_end.blank?
        errors.add(:window_start, "y fin son obligatorios para una franja horaria")
      elsif window_end <= window_start
        errors.add(:window_end, "debe ser posterior al horario de inicio")
      end
    end

    if time_window_mode == "preferred" && preferred_time.blank?
      errors.add(:preferred_time, "es obligatoria para hora preferida")
    end
  end
end
