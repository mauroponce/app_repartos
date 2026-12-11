class RecurringPreparationRequest < ApplicationRecord
  belongs_to :company

  # One claim per company and date survives concurrent requests and web workers.
  def self.enqueue(company:, date:)
    token = nil
    company.with_lock do
      request = find_or_initialize_by(company: company, scheduled_date: date)
      now = Time.current
      if request.new_record? || request.enqueued_at < 10.minutes.ago || (request.completed_at && request.completed_at < 1.minute.ago)
        token = SecureRandom.uuid
        request.update!(token: token, enqueued_at: now, completed_at: nil)
      end
    end
    return false unless token

    begin
      job = PrepareRecurringWorkJob.perform_later(company.id, date.iso8601, 1, token)
      raise "No se pudo encolar la preparación" unless job
    rescue StandardError
      where(company: company, scheduled_date: date, token: token).update_all(enqueued_at: 11.minutes.ago)
      raise
    end
    true
  end
end
