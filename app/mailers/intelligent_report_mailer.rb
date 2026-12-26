class IntelligentReportMailer < ApplicationMailer
  def summary(report_id, recipients)
    @report = IntelligentReport.find(report_id)
    @data = @report.snapshot.deep_symbolize_keys
    @company = @report.company
    mail(to: recipients, subject: "RutaHoy · #{report_label} · #{@report.period_start.strftime('%d/%m/%Y')}")
  end

  private

  def report_label
    @report.period_kind == "weekly" ? "Informe semanal" : "Informe diario"
  end
end
