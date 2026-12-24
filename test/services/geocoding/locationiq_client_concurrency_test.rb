require "test_helper"

class Geocoding::LocationiqClientConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "serializa solicitudes de distintas instancias del cliente" do
    mutex = Mutex.new
    active = 0
    maximum = 0
    response = Net::HTTPOK.new("1.1", "200", "OK")
    response.instance_variable_set(:@read, true)
    response.body = "[]"
    fake_http = Object.new
    fake_http.define_singleton_method(:use_ssl=) { |_| }
    fake_http.define_singleton_method(:open_timeout=) { |_| }
    fake_http.define_singleton_method(:read_timeout=) { |_| }
    fake_http.define_singleton_method(:request) do |_|
      mutex.synchronize { active += 1; maximum = [ maximum, active ].max }
      sleep 0.02
      mutex.synchronize { active -= 1 }
      response
    end
    with_stubbed_singleton(Net::HTTP, :new, ->(*) { fake_http }) do
      threads = 2.times.map do
        Thread.new { Geocoding::LocationiqClient.new(api_key: "test", min_interval: 0).send(:request_json, {}) }
      end
      threads.each(&:value)
    end
    assert_equal 1, maximum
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
