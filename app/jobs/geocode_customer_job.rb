class GeocodeCustomerJob < ApplicationJob
  queue_as :customer_imports
  limits_concurrency to: 1, key: ->(company_id, *) { "geocode-company-#{company_id}" }, duration: 10.minutes
  retry_on Geocoding::Deferred, Geocoding::Retryable, wait: :polynomially_longer, attempts: 5

  NullInterpreter = Object.new.tap { |object| def object.interpret(*) = nil }

  def perform(company_id, customer_id)
    customer = Customer.where(company_id: company_id).find_by(id: customer_id)
    return unless customer && !customer.located?
    return if customer.geocoding_requested_at && customer.geocoding_checked_at && customer.geocoding_checked_at >= customer.geocoding_requested_at
    address, city = customer.address, customer.city
    result = pipeline(company_id).call(
      { "address" => address, "city" => city, "province" => customer.company.province, "country" => "Argentina" })
    customer.reload
    return if customer.address != address || customer.city != city || customer.located?
    candidate = result["candidate"]
    review = {
      "version" => 1, "processed_at" => Time.current.iso8601,
      "original" => { "address" => address, "city" => city },
      "normalized" => result.fetch("normalized", {}).slice("original", "query", "street", "house_number", "city", "district", "province"),
      "precision" => result["precision"], "warnings" => Array(result["warnings"]).first(10).map { |text| text.to_s.first(255) },
      "candidates" => (result["candidates"].presence || [ candidate ].compact).first(10).map do |item|
        item.slice("provider", "label", "latitude", "longitude", "precision", "score", "rejections").tap do |entry|
          entry["label"] = entry["label"].to_s.first(255)
          entry["rejections"] = Array(entry["rejections"]).first(8).map { |reason| reason.to_s.first(255) }
        end
      end
    }
    if result["precision"] == "reliable" && candidate
      customer.update!(latitude: candidate.fetch("latitude"), longitude: candidate.fetch("longitude"),
        location_verification: "reliable", geocoding_precision: "reliable", geocoding_checked_at: Time.current, geocoding_review: review)
    else
      customer.update!(geocoding_precision: result["precision"], geocoding_checked_at: Time.current, geocoding_review: review)
    end
  end

  private

  def pipeline(company_id)
    Geocoding::Pipeline.new(company_id: company_id, gemini: NullInterpreter)
  end
end
