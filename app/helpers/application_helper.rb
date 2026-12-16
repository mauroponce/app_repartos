module ApplicationHelper
  def lucide_icon(name, size: 18, css_class: "ic")
    tag.svg(class: css_class, width: size, height: size, "aria-hidden": true) do
      tag.use(href: "#ic-#{name}")
    end
  end

  def status_pill(label, tone = :neutral)
    tone_class = case tone.to_sym
    when :ok, :green, :confirmed, :delivered, :published, :active then "pill pill-green"
    when :warn, :amber, :needs_review, :not_delivered, :rescheduled, :maintenance then "pill pill-amber"
    when :info, :blue, :in_progress then "pill pill-blue"
    else "pill pill-grey"
    end
    tag.span(label, class: tone_class)
  end

  def location_status_badge(status, manual: false)
    case status
    when "confirmed"
      label = manual ? "Confirmada (manual)" : "Confirmada"
      status_pill(label, :green)
    when "needs_review"
      status_pill("Revisar pin", :amber)
    else
      status_pill("Sin ubicar", :grey)
    end
  end

  def stop_status_badge(status)
    case status
    when "delivered" then status_pill("Entregado", :green)
    when "not_delivered" then status_pill("No entregado", :amber)
    when "rescheduled" then status_pill("Reprogramado", :amber)
    when "skipped" then status_pill("Omitido", :grey)
    else status_pill("Pendiente", :blue)
    end
  end

  def format_ars(amount)
    return nil if amount.blank?
    number_to_currency(amount, unit: "$", separator: ",", delimiter: ".", precision: 0)
  end

  def short_es_date(date)
    I18n.l(date, format: :short).capitalize
  rescue StandardError
    date.strftime("%d/%m")
  end
end
