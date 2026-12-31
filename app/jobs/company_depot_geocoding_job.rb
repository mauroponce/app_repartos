class CompanyDepotGeocodingJob < ApplicationJob
  queue_as :geocoding
  limits_concurrency to: 1, key: ->(*_args) { "locationiq" }, group: "locationiq", duration: 20.minutes
  retry_on Geocoding::LocationiqClient::RateLimitError, Geocoding::LocationiqClient::TemporaryError,
    wait: :polynomially_longer, attempts: 5

  def perform(company_id)
    company = Company.find_by(id: company_id)
    return unless company && company.depot_coordinates.nil?

    Companies::LocateDepot.call(company, client: Geocoding::LocationiqClient.new(raise_errors: true), retry_errors: true)
  end
end
