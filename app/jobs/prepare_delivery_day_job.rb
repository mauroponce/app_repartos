class PrepareDeliveryDayJob < ApplicationJob
  queue_as :default

  retry_on StandardError, wait: :polynomially_longer, attempts: 5

  def perform(company_id = nil, scheduled_date = nil)
    if company_id
      company = Company.find_by(id: company_id)
      Planning::PrepareDay.new(company: company, scheduled_date: Date.iso8601(scheduled_date.to_s)).call if company
      return
    end

    Company.active.find_each do |company|
      now = Time.current.in_time_zone(company.time_zone)
      hour, minute = company.default_departure_time.split(":").map(&:to_i)
      departure = now.change(hour: hour, min: minute, sec: 0)
      departure += 1.day if departure <= now
      minutes_until_departure = (departure - now) / 60
      next unless minutes_until_departure >= 120 && minutes_until_departure < 180

      self.class.perform_later(company.id, departure.to_date.iso8601)
    end
  end
end
