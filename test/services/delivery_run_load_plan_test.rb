require "test_helper"

class DeliveryRunLoadPlanTest < ActiveSupport::TestCase
  test "sums requested quantities by product and unit without mixing manual lines" do
    company = companies(:one)
    date = company.local_date + 1
    product = company.products.create!(name: "Gaseosa 2 L", unit: "unit", active: true)
    orders = [ 10, 15 ].map do |quantity|
      company.delivery_orders.create!(customer: customers(:one), scheduled_date: date,
        delivery_order_items_attributes: [ { product: product, description: product.name, unit: "unit", quantity: quantity },
          { description: "Caja eventual", unit: "box", quantity: 2 } ])
    end
    run = company.delivery_runs.new(name: "Ruta carga", scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: orders.map(&:id))
    rows = DeliveryRunLoadPlan.new(run: run).rows
    assert_equal 2, rows.size
    assert_equal 25.to_d, rows.find { |row| row.product_id == product.id }.quantity
    assert_equal 2, rows.find { |row| row.product_id == product.id }.order_count
    assert_equal 4.to_d, rows.find { |row| row.unit == "box" }.quantity
    assert_equal "box", rows.find { |row| row.unit == "box" }.unit
  end

  test "catalog renames do not rewrite or merge historical order descriptions" do
    company = companies(:one)
    date = company.local_date + 1
    product = company.products.create!(name: "Aceite 1 L", unit: "l")
    old_order = company.delivery_orders.create!(customer: customers(:one), scheduled_date: date,
      delivery_order_items_attributes: [ { product: product, quantity: "1.25" } ])
    product.update!(name: "Aceite 900 ml")
    new_order = company.delivery_orders.create!(customer: customers(:one), scheduled_date: date,
      delivery_order_items_attributes: [ { product: product, quantity: "2.5" } ])
    run = company.delivery_runs.new(name: "Histórico", scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ old_order.id, new_order.id ])
    rows = DeliveryRunLoadPlan.new(run: run).rows
    assert_equal [ [ "Aceite 1 L", 1.25.to_d ], [ "Aceite 900 ml", 2.5.to_d ] ], rows.map { |row| [ row.description, row.quantity ] }
    assert rows.all? { |row| row.product_id == product.id && row.order_count == 1 }
  end

  test "manual descriptions and units remain separate" do
    company = companies(:one)
    date = company.local_date + 1
    first = company.delivery_orders.create!(customer: customers(:one), scheduled_date: date,
      delivery_order_items_attributes: [ { description: "Surtido", unit: "kg", quantity: 1.5 } ])
    second = company.delivery_orders.create!(customer: customers(:one), scheduled_date: date,
      delivery_order_items_attributes: [ { description: "Surtido", unit: "l", quantity: 2.25 } ])
    run = company.delivery_runs.new(name: "Manual", scheduled_date: date, status: :draft)
    DeliveryRunPlanner.call(company: company, delivery_run: run, order_ids: [ first.id, second.id ])
    assert_equal [ [ "kg", 1.5.to_d ], [ "l", 2.25.to_d ] ], DeliveryRunLoadPlan.new(run: run).rows.map { |row| [ row.unit, row.quantity ] }
  end
end
