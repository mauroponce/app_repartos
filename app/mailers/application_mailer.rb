class ApplicationMailer < ActionMailer::Base
  default from: ENV.fetch("REPORT_EMAIL_FROM", "from@example.com")
  layout "mailer"
end
