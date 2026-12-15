# Driver identity and local weekly working hours are changed in one transaction.
class DriverSettings
  CLOCK = /\A(?:[01]\d|2[0-3]):[0-5]\d\z/
  COLORS = %w[#2362d4 #04806e #8544bf #c35614 #c73366 #147c9e #53632a #384361 #b72832 #6554db].freeze

  def self.save!(company:, driver:, attributes:, work_days: nil)
    raise ArgumentError, "El conductor pertenece a otra empresa" unless driver.company_id == company.id
    values = attributes.to_h.symbolize_keys
    if values[:usual_vehicle_id].present? && !company.vehicles.exists?(id: values[:usual_vehicle_id])
      raise ArgumentError, "El vehículo habitual pertenece a otra empresa"
    end
    periods = parse_work_days(work_days) unless work_days.nil?
    company.with_lock do
      driver.assign_attributes(values)
      driver.work_schedule_configured = true unless periods.nil?
      driver.save!
      unless periods.nil?
        driver.driver_work_periods.where.not(weekday: periods.keys).destroy_all
        periods.each do |weekday, times|
          period = driver.driver_work_periods.find_or_initialize_by(weekday: weekday)
          period.assign_attributes(company: company, starts_at_minute: times[0], ends_at_minute: times[1])
          period.save! if period.new_record? || period.changed?
        end
      end
    end
    driver
  end

  def self.parse_work_days(raw)
    values = raw.to_h
    raise ArgumentError, "Elegí los días de trabajo" unless values.keys.all? { |day| day.to_s.match?(/\A[1-7]\z/) }
    values.each_with_object({}) do |(day, entry), result|
      data = entry.to_h.stringify_keys
      next unless ActiveModel::Type::Boolean.new.cast(data["enabled"])
      start = data["start"].to_s
      finish = data["end"].to_s
      raise ArgumentError, "Revisá el turno del día #{day}" unless start.match?(CLOCK) && finish.match?(CLOCK)
      first = start[0, 2].to_i * 60 + start[3, 2].to_i
      last = finish[0, 2].to_i * 60 + finish[3, 2].to_i
      raise ArgumentError, "La salida debe ser posterior a la entrada" unless first < last
      result[day.to_i] = [ first, last ]
    end
  end
  private_class_method :parse_work_days
end
