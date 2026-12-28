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
    admin = @company.users.create!(name: "Admin", email_address: "foreign-type-admin@test.com", password: "password123", role: "admin")
    assert_raises(ContainerBalances::SetBalance::InvalidBalance) do
      ContainerBalances::SetBalance.call(customer: @customer, type: foreign, quantity: 1,
        actor: admin, reason: "Recuento inicial verificado")
    end
  end

  test "known zero and unknown opening stay distinct and confirmation keeps the movement history" do
    admin = @company.users.create!(name: "Admin", email_address: "envases-admin@test.com", password: "password123", role: "admin")
    balance = ContainerBalances::SetBalance.call(customer: @customer, type: @type, quantity: 0,
      actor: admin, reason: "Conteo inicial verificado")
    assert balance.opening_known?
    assert_equal 0, balance.quantity
    assert_equal "initial", @customer.water_container_movements.last.kind

    other = @company.returnable_container_types.create!(name: "Bidón grande")
    unknown = @customer.customer_container_balances.create!(company: @company, returnable_container_type: other,
      quantity: -2, opening_known: false, ledger_write: true)
    assert_not unknown.opening_known?
    confirmed = ContainerBalances::SetBalance.call(customer: @customer, type: other, quantity: 3,
      actor: admin, reason: "Conteo físico confirmado")
    assert_equal [ true, 3 ], [ confirmed.opening_known?, confirmed.quantity ]
    assert_equal [ -2, 3, 5 ], @customer.water_container_movements.last.attributes.values_at("balance_before", "balance_after", "delta")
  end

  test "container names ignore case and repeated spaces" do
    duplicate = @company.returnable_container_types.new(name: "  SIFÓN  ")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:name], "ya existe en esta empresa"
  end
end
