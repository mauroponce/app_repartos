module ApplicationHelper
  def lucide_icon(name, size: 18, css_class: "ic")
    tag.svg(class: css_class, width: size, height: size, "aria-hidden": true) do
      tag.use(href: "#ic-#{name}")
    end
  end

  def status_pill(label, tone = :neutral)
    tone_class = case tone.to_sym
    when :ok, :green, :confirmed, :delivered, :published, :active, :resolved then "pill pill-green"
    when :warn, :amber, :needs_review, :not_delivered, :partially_delivered, :rescheduled, :maintenance, :open then "pill pill-amber"
    when :danger, :red then "pill pill-danger"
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
      status_pill("Ubicación aproximada", :amber)
    else
      status_pill("Sin ubicar", :grey)
    end
  end

  def stop_status_badge(status)
    case status
    when "visited" then status_pill("Visita realizada", :green)
    when "delivered" then status_pill("Entregado", :green)
    when "no_purchase" then status_pill("Sin compra", :green)
    when "partially_delivered" then status_pill("Entrega parcial", :amber)
    when "not_delivered" then status_pill("No entregado", :amber)
    when "rescheduled" then status_pill("Reprogramado", :amber)
    when "skipped" then status_pill("Omitido", :grey)
    else status_pill("Pendiente", :blue)
    end
  end

  def planning_stop_status_badge(stop)
    if stop.status == "pending" && stop.scheduled_date < Time.current.in_time_zone(stop.company.time_zone).to_date
      status_pill("No realizada", :amber)
    elsif stop.scheduled_date < Time.current.in_time_zone(stop.company.time_zone).to_date && stop.closed? && stop.status != "rescheduled"
      status_pill("Completada", :green)
    else
      stop_status_badge(stop.status)
    end
  end

  def incident_status_badge(status)
    label = Incident::STATUS_LABELS[status] || status
    tone = case status
    when "open" then :amber
    when "in_progress" then :blue
    when "resolved" then :green
    else :neutral
    end
    status_pill(label, tone)
  end

  def whatsapp_phone_link(raw_phone)
    return nil if raw_phone.blank?

    digits = raw_phone.to_s.gsub(/\D/, "")
    digits = "549#{digits}" if digits.length == 10
    if digits.length.between?(8, 15)
      link_to "https://wa.me/#{digits}", target: "_blank", rel: "noopener noreferrer", class: "ix-phone", title: "Abrir WhatsApp" do
        safe_join([ raw_phone.to_s, lucide_icon("ArrowUpRight", size: 13) ])
      end
    else
      ERB::Util.html_escape(raw_phone)
    end
  end

  def format_ars(amount)
    return nil if amount.blank?
    number_to_currency(amount, unit: "$", separator: ",", delimiter: ".", precision: 0)
  end

  def short_es_date(date)
    I18n.l(date.to_date, format: :short, locale: :es).capitalize
  rescue StandardError
    date.strftime("%d/%m")
  end

  def es_date(date)
    return nil if date.blank?

    I18n.l(date.to_date, format: :default, locale: :es)
  end

  def es_datetime(timestamp)
    return nil if timestamp.blank?

    I18n.l(timestamp.in_time_zone(Company::BUENOS_AIRES_TIME_ZONE), format: :default, locale: :es)
  end

  def format_company_time(timestamp)
    return nil if timestamp.blank?

    timestamp.in_time_zone(Company::BUENOS_AIRES_TIME_ZONE).strftime("%H:%M")
  rescue ArgumentError
    timestamp.strftime("%H:%M")
  end
end
