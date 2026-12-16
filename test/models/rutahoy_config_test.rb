require "test_helper"

class RutahoyConfigTest < ActiveSupport::TestCase
  test "returns configured r2.dev pmtiles url" do
    with_env("PMTILES_URL" => "https://pub-1234567890abcdef.r2.dev/amba.pmtiles") do
      assert_equal "https://pub-1234567890abcdef.r2.dev/amba.pmtiles", Rutahoy::Config.pmtiles_url
    end
  end

  test "ignores unconfigured placeholder pmtiles urls" do
    [
      "",
      "   ",
      "https://pub-<id>.r2.dev/amba.pmtiles",
      "https://pub-REEMPLAZAR_ID.r2.dev/amba.pmtiles",
      "https://tiles.tu-dominio.com/amba.pmtiles"
    ].each do |placeholder|
      with_env("PMTILES_URL" => placeholder) do
        assert_nil Rutahoy::Config.pmtiles_url, "Expected placeholder #{placeholder.inspect} to be treated as nil"
      end
    end
  end

  private

  def with_env(overrides)
    previous = overrides.keys.index_with { |k| ENV[k] }
    overrides.each { |k, v| ENV[k] = v }
    yield
  ensure
    previous.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
