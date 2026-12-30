require "test_helper"

class StopProductLines::PrepareAdditionalTest < ActiveSupport::TestCase
  test "conserva el pedido explícito y suma sólo las otras previsiones habituales" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Productos previstos", province_name: "Buenos Aires", business_type: "water_delivery",
      water_catalog_only: true, dynamic_delivery_enabled: true, water_20l_enabled: false, water_12l_enabled: false)
    customer = company.customers.create!(name: "Cliente", street: "Belgrano", street_number: "100", locality: locality)
    requested = company.products.create!(name: "Soda", sale_unit: "unit", price: 2000, position: 1)
    usual = company.products.create!(name: "Agua", sale_unit: "unit", price: 1500, position: 2)
    customer.customer_products.create!(company: company, product: requested, usual_quantity: 3)
    customer.customer_products.create!(company: company, product: usual, usual_quantity: 2)
    stop = company.stops.create!(customer: customer, scheduled_date: Date.current)
    stop.stop_product_lines.create!(company: company, product: requested, product_name: requested.name, sale_unit: requested.sale_unit,
      planned_quantity: 5, unit_price: 1800, requested: true)

    StopProductLines::PrepareAdditional.call(stop)

    assert_equal 2, stop.stop_product_lines.count
    assert_equal [ 5, BigDecimal("1800"), true ], stop.stop_product_lines.find_by!(product: requested).attributes.values_at("planned_quantity", "unit_price", "requested")
    assert_equal [ 2, false ], stop.stop_product_lines.find_by!(product: usual).attributes.values_at("planned_quantity", "requested")
  end
end
