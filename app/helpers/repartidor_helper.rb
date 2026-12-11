module RepartidorHelper
  def driver_visit_time(visit)
    schedule = visit.delivery_orders.first || visit.delivery_schedule
    schedule ? schedule_time(schedule) : "Sin horario indicado"
  end

  def driver_navigation_url(visit)
    if visit.current_customer_location?
      latitude, longitude = visit.customer.latitude, visit.customer.longitude
      "https://www.openstreetmap.org/?#{ { mlat: latitude, mlon: longitude }.to_query }#map=16/#{latitude}/#{longitude}"
    elsif visit.customer_address.present?
      "https://www.openstreetmap.org/search?#{ { query: visit.customer_address }.to_query }"
    end
  end

  def driver_navigation_label(visit)
    visit.current_customer_location? ? "Ver ubicación en OpenStreetMap" : "Buscar dirección en OpenStreetMap"
  end
end
