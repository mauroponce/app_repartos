module IncidentsHelper
  def v4_incident_status(incident)
    Incident::VISIBLE_STATUSES.fetch(incident.status)
  end

  def v4_incident_outcome(incident)
    { "partial" => "Entrega parcial", "failed" => "No realizada", "pending_notice" => "Aviso pendiente", "route_problem" => "Problema en ruta", "automatic" => "Alerta automática" }.fetch(incident.outcome, "Reporte")
  end

  def v4_incident_label(incident)
    incident.customer&.name || incident.delivery_run&.vehicle&.name || "En la ruta"
  end

  def v4_incident_time(incident)
    (incident.occurred_at || incident.created_at).in_time_zone(Current.company.time_zone).strftime("%H:%M")
  end

  def v4_incident_date(incident)
    I18n.l((incident.occurred_at || incident.created_at).in_time_zone(Current.company.time_zone).to_date, format: :short)
  end

  def v4_phone(value)
    return if value.blank?
    visible = value.to_s
    if (digits = v4_whatsapp_digits(visible))
      link_to visible, "https://wa.me/#{digits}", class: "ixPhone", target: "_blank", rel: "noopener noreferrer"
    else
      content_tag(:span, visible, class: "ixPhone")
    end
  end

  def v4_whatsapp_digits(value)
    international = value.to_s.strip.gsub(/[\s().-]/, "")
    international.delete_prefix("+") if international.match?(/\A\+[1-9]\d{7,14}\z/)
  end
end
