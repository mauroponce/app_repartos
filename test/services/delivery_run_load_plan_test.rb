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
end
