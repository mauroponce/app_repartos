require "test_helper"

class ReturnableContainersTest < ActiveSupport::TestCase
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Envases dinámicos")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    @customer = @company.customers.create!(name: "Cliente", street: "Mitre", locality: @locality)
    @type = @company.returnable_container_types.create!(name: "Sifón")
  end

  test "shared returnables, packs and disposable products calculate without assuming returns" do
    product = @company.products.create!(name: "Soda", price: 100, returnable_container_type: @type)
    pack = @company.products.create!(name: "Pack", price: 500, returnable_container_type: @type, containers_per_unit: 6)
    disposable = @company.products.create!(name: "Botellas", price: 200)
    stop = @company.stops.create!(customer: @customer, scheduled_date: Date.current)
    items = [ [ product, 2 ], [ pack, 1 ], [ disposable, 5 ] ].map do |entry, delivered|
      StopProductLine.new(company: @company, stop: stop, product: entry, product_name: entry.name, sale_unit: entry.sale_unit,
        container_snapshot_known: true, returnable_container_type: entry.returnable_container_type,
        containers_per_unit: entry.returnable_container_type_id ? entry.containers_per_unit : nil, delivered_quantity: delivered)
    end
    totals = ContainerBalances::VisitQuantities.call(company: @company, lines: items, returns: { @type.id => 1 })
    assert_equal({ delivered: 8, returned: 1 }, totals.fetch(@type.id))
    assert_equal 1, totals.size
    totals = ContainerBalances::VisitQuantities.call(company: @company, lines: [], returns: { @type.id => 2 })
    assert_equal({ delivered: 0, returned: 2 }, totals.fetch(@type.id))
  end

  test "new visit freezes type and conversion factor" do
    product = @company.products.create!(name: "Pack", price: 500, returnable_container_type: @type, containers_per_unit: 6)
    @customer.customer_products.create!(company: @company, product: product, usual_quantity: 2)
    @customer.customer_schedules.create!(company: @company, weekday: Date.current.cwday, interval_weeks: 1, starts_on: Date.current)
    Planning::MaterializeDayStops.new(company: @company, scheduled_date: Date.current).call
    line = @company.stops.find_by!(customer: @customer).stop_product_lines.find_by!(product: product)
    another = @company.returnable_container_types.create!(name: "Otro")
    product.update!(returnable_container_type: another, containers_per_unit: 4)
    assert_equal [ @type.id, 6, true ], [ line.reload.returnable_container_type_id, line.containers_per_unit, line.container_snapshot_known? ]
    assert_not line.update(containers_per_unit: 4)
  end

  test "tenant isolation and factor validation" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1, water_price_12l: 1)
    foreign = other.returnable_container_types.first
    product = @company.products.new(name: "Pack", price: 50, returnable_container_type: @type, containers_per_unit: 0)
    assert_not product.valid?
    entry = @customer.customer_container_balances.new(company: @company, returnable_container_type: foreign, quantity: 1, opening_known: true)
    assert_not entry.valid?
  end
end
