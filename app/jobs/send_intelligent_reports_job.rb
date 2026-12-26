class SendIntelligentReportsJob < ApplicationJob
  queue_as :default

  def perform(now = Time.current)
    return unless mail_configured?

    Company.active.where(business_type: "water_delivery", report_email_enabled: true).find_each do |company|
      local = now.in_time_zone(company.time_zone)
      next unless company.report_email_hour == local.hour && company.report_email_days.include?(local.to_date.cwday)

      start = if company.report_email_frequency == "weekly"
        (local.to_date - 1.week).beginning_of_week(:monday)
      else
        local.to_date
      end
      ending = company.report_email_frequency == "weekly" ? start + 6.days : start
      report = company.intelligent_reports.create_or_find_by!(period_kind: company.report_email_frequency, period_start: start) do |record|
        record.period_end = ending
      end
      report.refresh!
      wanted = company.report_email_recipients.map(&:downcase)
      recipients = company.admins.where(active: true).pluck(:email_address).select { |email| wanted.include?(email.downcase) }
      next if recipients.empty?

      claimed = report.with_lock do
        next false if report.send_attempted_at

        report.update!(send_attempted_at: now)
        true
      end
      next unless claimed

      IntelligentReportMailer.summary(report.id, recipients).deliver_now
      report.update!(sent_at: Time.current)
    rescue StandardError => error
      Rails.error.report(error, handled: true, context: { company_id: company.id })
    end
  end

  private

  def mail_configured?
    Rails.env.test? || (ENV["SMTP_ADDRESS"].present? && ENV["REPORT_EMAIL_FROM"].present?)
  end
end
