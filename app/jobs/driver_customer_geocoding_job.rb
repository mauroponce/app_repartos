class DriverCustomerGeocodingJob < ApplicationJob
  queue_as :geocoding
  limits_concurrency to: 1, key: ->(*_args) { "locationiq" }, group: "locationiq", duration: 20.minutes
  retry_on Geocoding::LocationiqClient::RateLimitError, Geocoding::LocationiqClient::TemporaryError,
    wait: :polynomially_longer, attempts: 5

  def perform(customer_id, locationiq_client: nil)
    customer = Customer.find_by(id: customer_id)
    return unless customer && customer.location_status == "unlocated"
    address = [ customer.street, customer.street_number, customer.locality_id ]
    client = locationiq_client || Geocoding::LocationiqClient.new(raise_errors: true)
    return unless client.configured?

    candidates = client.forward_geocode(street: customer.street, street_number: customer.street_number,
      locality: customer.locality, province_name: customer.locality.province_name, limit: 3)
    candidate = Geocoding::CandidateSelection.unambiguous(candidates)
    return unless candidate

    applied = false
    customer.with_lock do
      next unless customer.location_status == "unlocated" && !customer.location_manually_confirmed? &&
        [ customer.street, customer.street_number, customer.locality_id ] == address
      applied = customer.apply_location!(latitude: candidate.latitude, longitude: candidate.longitude,
        status: candidate.precise ? "confirmed" : "needs_review", precision: candidate.precision)
    end
    return unless applied

    today = Time.current.in_time_zone(customer.company.time_zone).to_date
    routes = customer.company.delivery_routes.joins(:stops)
      .where(stops: { customer_id: customer.id, status: "pending" })
      .where("delivery_routes.scheduled_date >= ?", today)
      .where(status: %w[draft published]).distinct.to_a
    Planning::RefreshRoutes.call(routes: routes)
  end
end
