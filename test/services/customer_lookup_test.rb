require "test_helper"

class CustomerLookupTest < ActiveSupport::TestCase
  test "shared search finds identity address and contact without crossing companies" do
    customer = companies(:one).customers.create!(name: "Kiosco Norte", address: "Mitre 123", city: "Adrogué",
      external_code: "COD-900", contact: "Elena", phone: "1144445555")
    [ "Kiosco", "COD-900", "Mitre", "Adrogué", "Elena", "1144445555" ].each do |query|
      assert_includes CustomerLookup.results(company: companies(:one), query: query), customer
      assert_not_includes CustomerLookup.results(company: companies(:two), query: query), customer
    end
  end
end
