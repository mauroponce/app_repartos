require "test_helper"

class CommercialOpportunitiesRefreshTest < ActiveSupport::TestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Comercial")
    @company = Company.create!(name: "Agua comercial", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600, commercial_suggestions_enabled: true)
    @customer = @company.customers.create!(name: "Cliente habitual", street: "Mitre", locality: locality)
    @water = @company.products.find_by!(historical_key: "water_20l")
    @today = Date.current
  end

  test "detecta reposición con compras efectivas, ignora visitas sin compra y pedidos pendientes" do
    [ 49, 42, 35, 28, 21, 14 ].each { |days| purchase(days_ago: days, quantity: 2) }
    @company.stops.create!(customer: @customer, scheduled_date: @today - 2, status: "no_purchase",
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    refresh
    item = @company.commercial_opportunities.find_by!(kind: "replenishment")
    assert_includes item.explanation, "14 días"
    assert_includes item.explanation, "2 ×"
    assert_equal "pending", item.status
    item.update!(status: "dismissed")
    refresh
    assert_equal "dismissed", item.reload.status
    @company.stops.create!(customer: @customer, scheduled_date: @today + 2, status: "pending",
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    refresh
    assert_equal "dismissed", item.reload.status
    assert @company.commercial_opportunities.visible.empty?
  end

  test "no recomienda cliente nuevo, compra ocasional ni venta anulada" do
    purchase(days_ago: 45, quantity: 2)
    purchase(days_ago: 20, quantity: 2)
    refresh
    assert_empty @company.commercial_opportunities
    [ 180, 130, 90, 30 ].each { |days| purchase(days_ago: days, quantity: 2) }
    refresh
    assert_empty @company.commercial_opportunities
    @company.stops.update_all(water_delivered_20l: 0)
    @company.stop_product_lines.update_all(delivered_quantity: 0)
    refresh
    assert_empty @company.commercial_opportunities
  end

  test "deshabilitada no genera sugerencias y respeta empresa" do
    [ 49, 42, 35, 28, 21, 14 ].each { |days| purchase(days_ago: days, quantity: 2) }
    @company.update!(commercial_suggestions_enabled: false)
    assert_equal 0, refresh
    assert_empty @company.commercial_opportunities
    @company.update!(commercial_suggestions_enabled: true)
    refresh
    assert_equal 1, @company.commercial_opportunities.count
  end

  test "umbrales configurables evitan señales con evidencia insuficiente" do
    [ 49, 42, 35, 28, 21, 14 ].each { |days| purchase(days_ago: days, quantity: 2) }
    @company.update!(commercial_min_purchases: 8)
    refresh
    assert_empty @company.commercial_opportunities
    @company.update!(commercial_min_purchases: 4, commercial_delay_multiplier: 2.5)
    refresh
    assert_empty @company.commercial_opportunities
    @company.update!(commercial_delay_multiplier: 1.5)
    refresh
    assert_equal 1, @company.commercial_opportunities.count
  end

  test "una compra nueva conserva el resultado convertido y crea otra señal sólo si vuelve a atrasarse" do
    [ 49, 42, 35, 28, 21, 14 ].each { |days| purchase(days_ago: days, quantity: 2) }
    refresh
    old = @company.commercial_opportunities.sole
    old.update!(status: "converted", result_action: "create_order", result_stop: @company.stops.order(:id).last)
    purchase(days_ago: 1, quantity: 2)
    CommercialOpportunities::Refresh.new(company: @company, today: @today + 15).call
    assert_equal "converted", old.reload.status
    assert_equal "create_order", old.result_action
    assert_equal 2, @company.commercial_opportunities.count
    assert_equal 1, @company.commercial_opportunities.where(status: "pending").count
  end

  test "tres visitas sin compra generan una posible pérdida sin contar como venta" do
    [ 49, 42, 35, 28, 21, 14 ].each { |days| purchase(days_ago: days, quantity: 2) }
    [ 10, 6, 2 ].each do |days|
      @company.stops.create!(customer: @customer, scheduled_date: @today - days, status: "no_purchase",
        water_unit_price_20l: 1000, water_unit_price_12l: 600)
    end
    refresh
    item = @company.commercial_opportunities.find_by!(kind: "lapsed")
    assert_includes item.explanation, "3 visitas sin compra"
    assert_nil @company.commercial_opportunities.find_by(kind: "replenishment")
  end

  test "detecta disminución sostenida y producto antes habitual" do
    [ 56, 49, 42, 35 ].each do |days|
      purchase(days_ago: days, quantity: 4)
      stop = @company.stops.find_by!(customer: @customer, scheduled_date: @today - days)
      stop.update!(water_planned_12l: 1, water_delivered_12l: 1)
    end
    [ 28, 21, 14, 7 ].each { |days| purchase(days_ago: days, quantity: 2) }
    refresh
    assert @company.commercial_opportunities.exists?(kind: "decline")
    former = @company.commercial_opportunities.find_by!(kind: "former_product")
    assert_equal @company.products.find_by!(historical_key: "water_12l"), former.product
    assert_includes former.explanation, "no lo incluyó"
    @company.stops.create!(customer: @customer, scheduled_date: @today + 2, status: "pending",
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    refresh
    assert @company.commercial_opportunities.visible.exists?(kind: "former_product")
    assert @company.commercial_opportunities.visible.exists?(kind: "decline")
  end

  test "cliente inactivo deja de recibir sugerencias" do
    [ 49, 42, 35, 28, 21, 14 ].each { |days| purchase(days_ago: days, quantity: 2) }
    refresh
    assert_equal "pending", @company.commercial_opportunities.sole.status
    @customer.update!(active: false)
    refresh
    assert_equal "expired", @company.commercial_opportunities.sole.reload.status
  end

  test "resultado comercial debe corresponder al mismo cliente" do
    [ 49, 42, 35, 28, 21, 14 ].each { |days| purchase(days_ago: days, quantity: 2) }
    refresh
    other = @company.customers.create!(name: "Otro", street: "Paz", locality: @customer.locality)
    stop = @company.stops.create!(customer: other, scheduled_date: @today,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    item = @company.commercial_opportunities.sole
    assert_not item.update(result_stop: stop)
    assert_includes item.errors.full_messages.join, "cliente"
  end

  private

  def purchase(days_ago:, quantity:)
    @company.stops.create!(customer: @customer, scheduled_date: @today - days_ago, status: "delivered",
      water_planned_20l: quantity, water_delivered_20l: quantity,
      water_unit_price_20l: 1000, water_unit_price_12l: 600, completed_at: (@today - days_ago).to_time)
  end

  def refresh
    CommercialOpportunities::Refresh.new(company: @company, today: @today).call
  end
end
