require "test_helper"

class Geocoding::LocationiqClientTest < ActiveSupport::TestCase
  test "same house number on another street is rejected" do
    client = Geocoding::LocationiqClient.new(api_key: "test")
    candidate = client.send(:build_candidate, {
      "lat" => "-34.70", "lon" => "-58.40", "display_name" => "Otra calle 100",
      "address" => { "road" => "Otra calle", "house_number" => "100", "city" => "Banfield" },
      "matchquality" => { "matchcode" => "exact", "matchlevel" => "house_number" }
    }, expected_street: "Maipú", expected_number: "100", expected_locality: "Banfield")
    assert_nil candidate
  end

  test "calle sin altura conserva precisión aproximada" do
    candidate = Geocoding::LocationiqClient.new(api_key: "test").send(:build_candidate, {
      "lat" => "-34.78", "lon" => "-58.39", "display_name" => "Bynnon, José Mármol",
      "address" => { "road" => "Bynnon", "town" => "José Mármol" },
      "matchquality" => { "matchcode" => "exact", "matchlevel" => "street" }
    }, expected_street: "Bynnon", expected_number: "1800", expected_locality: "José Mármol")

    assert_equal "needs_review", candidate.location_status
    assert_equal "street", candidate.precision
    assert_not candidate.precise
  end

  test "interpolaciones no se consideran exactas para confirmación masiva" do
    client = Geocoding::LocationiqClient.new(api_key: "test")
    item = { "lat" => "-34.7", "lon" => "-58.4", "address" => { "road" => "Mitre", "house_number" => "100", "city" => "Banfield" },
      "matchquality" => { "matchcode" => "interpolated", "matchlevel" => "house_number" } }
    candidate = client.send(:build_candidate, item, expected_street: "Mitre", expected_number: "100", expected_locality: "Banfield")
    assert_not candidate.precise
    item["matchquality"]["matchcode"] = "exact"
    assert client.send(:build_candidate, item, expected_street: "Mitre", expected_number: "100", expected_locality: "Banfield").precise
    item["address"]["city"] = "Banfield Oeste"
    assert_nil client.send(:build_candidate, item, expected_street: "Mitre", expected_number: "100", expected_locality: "Banfield")
    item["address"]["city"] = "Banfield"
    assert_not client.send(:build_candidate, item, expected_street: "Mitre", expected_number: "100 bis", expected_locality: "Banfield").precise
    item["address"]["state"] = "Córdoba"
    assert_nil client.send(:build_candidate, item, expected_street: "Mitre", expected_number: "100", expected_locality: "Banfield", expected_province: "Buenos Aires")
  end

  test "search_address usa la provincia de la localidad y agrega partido solo si es ambigua" do
    gerli = Locality.create!(georef_id: "1", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lanús", name: "Gerli", name_ambiguous: true)
    palermo = Locality.create!(georef_id: "2", province_code: "AR-C", province_name: "Ciudad Autónoma de Buenos Aires", department_name: "Comuna 14", name: "Palermo")

    client = Geocoding::LocationiqClient.new(api_key: "test")
    calls = []
    client.define_singleton_method(:search) { |**kwargs| calls << kwargs; [] }

    client.search_address(street: "Pavón", street_number: "100", locality: gerli)
    client.search_address(street: "Honduras", street_number: "5000", locality: palermo)

    assert_equal({ street: "Pavón", street_number: "100", locality: "Gerli", province: "Buenos Aires", county: "Lanús", limit: 5 }, calls[0])
    assert_equal "Ciudad Autónoma de Buenos Aires", calls[1][:province]
    assert_nil calls[1][:county]
  end

  test "lanza RateLimitError cuando LocationIQ responde HTTP 429" do
    client = Geocoding::LocationiqClient.new(api_key: "test", min_interval: 0)
    fake_response = Struct.new(:code, :body) do
      def is_a?(klass)
        return false if klass == Net::HTTPSuccess
        super
      end
    end.new("429", "Rate Limited")

    fake_http = Object.new
    fake_http.define_singleton_method(:use_ssl=) { |_| }
    fake_http.define_singleton_method(:open_timeout=) { |_| }
    fake_http.define_singleton_method(:read_timeout=) { |_| }
    fake_http.define_singleton_method(:request) { |_| fake_response }

    with_stubbed_singleton(Net::HTTP, :new, ->(*) { fake_http }) do
      assert_raises(Geocoding::LocationiqClient::RateLimitError) do
        client.search(street: "Maipú", street_number: "380", locality: "Banfield", province: "Buenos Aires")
      end
    end
  end

  test "respeta min_interval entre búsqueda estructurada y fallback de texto libre" do
    client = Geocoding::LocationiqClient.new(api_key: "test", min_interval: 0.5)
    sleep_calls = []
    empty_response = Struct.new(:code, :body) do
      def is_a?(klass)
        klass == Net::HTTPSuccess || super
      end
    end.new("200", "[]")

    fake_http = Object.new
    fake_http.define_singleton_method(:use_ssl=) { |_| }
    fake_http.define_singleton_method(:open_timeout=) { |_| }
    fake_http.define_singleton_method(:read_timeout=) { |_| }
    fake_http.define_singleton_method(:request) { |_| empty_response }

    client.define_singleton_method(:sleep) { |seconds| sleep_calls << seconds }

    with_stubbed_singleton(Net::HTTP, :new, ->(*) { fake_http }) do
      client.search(street: "Maipú", street_number: "380", locality: "Banfield", province: "Buenos Aires")
    end

    assert_equal 2, sleep_calls.size
    assert sleep_calls.first > 0
  end

  test "forward_geocode arma query 'calle altura, localidad, provincia, Argentina' y clasifica confirmed vs needs_review" do
    lomas = Locality.create!(georef_id: "10", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lomas de Zamora", name: "Lomas de Zamora")
    client = Geocoding::LocationiqClient.new(api_key: "test", min_interval: 0.5)
    requested_uris = []
    sleep_calls = []
    client.define_singleton_method(:sleep) { |seconds| sleep_calls << seconds }

    responses = [
      [
        {
          "lat" => "-34.7611234",
          "lon" => "-58.4035678",
          "display_name" => "8420, Avenida Hipólito Yrigoyen, Lomas de Zamora, Buenos Aires, Argentina",
          "address" => { "road" => "Avenida Hipólito Yrigoyen", "house_number" => "8420", "city" => "Lomas de Zamora" },
          "matchquality" => { "matchcode" => "exact", "matchlevel" => "house_number" }
        }
      ].to_json,
      [
        {
          "lat" => "-34.7123000",
          "lon" => "-58.4456000",
          "display_name" => "Camino Negro, Villa Fiorito, Lomas de Zamora, Buenos Aires, Argentina",
          "address" => { "road" => "Camino Negro", "suburb" => "Lomas de Zamora" }
        }
      ].to_json
    ]

    fake_http = Object.new
    fake_http.define_singleton_method(:use_ssl=) { |_| }
    fake_http.define_singleton_method(:open_timeout=) { |_| }
    fake_http.define_singleton_method(:read_timeout=) { |_| }
    fake_http.define_singleton_method(:request) do |req|
      requested_uris << req.uri
      body = responses.shift
      Struct.new(:code, :body) do
        def is_a?(klass)
          klass == Net::HTTPSuccess || super
        end
      end.new("200", body)
    end

    with_stubbed_singleton(Net::HTTP, :new, ->(*) { fake_http }) do
      exact = client.forward_geocode(street: "Av. Hipólito Yrigoyen", street_number: "8420", locality: lomas, province_name: "Buenos Aires")
      approx = client.forward_geocode(street: "Camino Negro y Recondo", street_number: nil, locality: lomas, province_name: "Buenos Aires")

      assert_equal "confirmed", exact.first.location_status
      assert_in_delta(-34.7611234, exact.first.latitude, 0.00001)
      assert_empty approx
    end

    first_params = URI.decode_www_form(requested_uris.first.query).to_h
    assert_equal "Av. Hipólito Yrigoyen 8420, Lomas de Zamora, Buenos Aires, Argentina", first_params["q"]
    assert_equal 2, sleep_calls.size
  end

  private

  def with_stubbed_singleton(target, method_name, replacement)
    original = target.method(method_name)
    target.define_singleton_method(method_name, replacement)
    yield
  ensure
    target.define_singleton_method(method_name, original)
  end
end
