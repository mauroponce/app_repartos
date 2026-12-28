require "application_system_test_case"

class WaterImportedPlanningTest < ApplicationSystemTestCase
  test "administración prepara y publica el recorrido importado en su orden habitual" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Distribuidora", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 2000, water_price_12l: 1500, use_vehicles: false)
    admin = company.users.create!(name: "Admin", email_address: "admin-plan-#{SecureRandom.hex(4)}@test.local", role: "admin", password: "password123")
    3.times do |index|
      company.users.create!(name: "Repartidor #{index + 1}", email_address: "plan-#{index}-#{SecureRandom.hex(4)}@test.local", role: "driver", password: "password123")
    end
    path = Rails.root.join("test/fixtures/files/agua_v2_300.xlsx")
    workbook = File.open(path, "rb") { |file| Imports::ParseWaterWorkbookV2.new(io: file).call }
    routes = workbook.routes.select do |item|
      data = item[:data]
      Locality.normalize_text(data["Día de entrega"]) == "lunes" && Locality.normalize_text(data["Frecuencia"]) == "semanal" && data["Repartidor"] == "Repartidor 1"
    end.first(2)
    assert_equal 2, routes.size
    codes = routes.map { |row| row[:data]["Código cliente"] }
    parsed = Imports::ParseWaterWorkbookV2::Result.new(clients: workbook.clients.select { |row| codes.include?(row[:data]["Código cliente"]) },
      products: workbook.products, container_types: workbook.container_types,
      usual_consumptions: workbook.usual_consumptions.select { |row| codes.include?(row[:data]["Código cliente"]) },
      opening_containers: workbook.opening_containers.select { |row| codes.include?(row[:data]["Código cliente"]) }, routes: routes, errors: [])
    approval = Imports::ApproveWaterWorkbookV2.new(company: company, parsed: parsed, actor: admin).call
    Imports::CommitWaterWorkbookV2.new(company: company, parsed: parsed, actor: admin, import_key: "browser", approval_reference: approval.reference).call
    company.customers.each { |customer| customer.update!(latitude: -34.74, longitude: -58.41, location_status: "confirmed") }
    date = company.customer_schedules.where(weekday: 1).map(&:next_visit_on).max

    visit login_path
    fill_in "email_address", with: admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path, wait: 20
    visit admin_planning_path(date: date)
    assert_current_path admin_planning_path(date: date), wait: 20
    route = company.delivery_routes.find_by!(scheduled_date: date)
    assert_equal 2, route.stops.count
    assert_equal route.stops.map(&:water_usual_order).compact.sort, route.stops.map(&:water_usual_order).compact
    visit admin_planning_path(date: date, tab: "driver", route_id: route.id)
    assert_text "Orden habitual"
    visit admin_planning_path(date: date)
    click_button "Publicar rutas (1)"
    assert_text "Se publicaron 1 ruta(s)"
    assert_equal "published", route.reload.status
  end
end
