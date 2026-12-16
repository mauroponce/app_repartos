require "test_helper"

class Geocoding::LocationiqClientTest < ActiveSupport::TestCase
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

    assert_equal 1, sleep_calls.size
    assert sleep_calls.first > 0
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
