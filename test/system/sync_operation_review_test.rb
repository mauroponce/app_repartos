require "application_system_test_case"

class SyncOperationReviewTest < ApplicationSystemTestCase
  test "revisa versión desactualizada y reintenta el cierre pendiente sin editar datos técnicos" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Versión revisada")
    company = Company.create!(name: "Agua revisión actual", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 600)
    admin = company.users.create!(name: "Admin", email_address: "stale-admin@test.com", password: "password123", role: "admin")
    driver = company.users.create!(name: "Chofer", email_address: "stale-driver@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Cliente", street: "Mitre", locality: locality, water_account_opening_known: true)
    route = company.delivery_routes.create!(driver: driver, scheduled_date: Date.current, status: "published")
    stop = company.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current,
      water_unit_price_20l: 1000, water_unit_price_12l: 600)
    payload = { stop_id: stop.id, payload_version: 2, water_visit_version: stop.water_visit_version, status: "delivered",
      water_delivered_20l: 1, water_delivered_12l: 0, water_returned_20l: 0, water_returned_12l: 0,
      payments: { cash: "1000", transfer: "0" }, water_extra_confirmed: true }
    customer.touch
    rejected = DriverSync::ProcessOperation.new(user: driver, params: { action: "close_stop", operation_id: SecureRandom.uuid, payload: payload }).call.operation
    assert_equal "conflict", rejected.status
    visit login_path
    fill_in "email_address", with: admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
    visit admin_sync_operation_path(rejected)
    assert_text "Productos y precios actuales"
    check "Comparé la venta, los cobros y los envases declarados con los datos actuales"
    fill_in "Motivo de la resolución", with: "Entrega y cobro cotejados con el chofer"
    click_button "Corregir y reintentar"
    assert_text "Conciliado por Admin"
    assert_equal "delivered", stop.reload.status
    assert_equal 1, stop.water_payments.count
    assert_equal payload.deep_stringify_keys, rejected.reload.payload
  end

  test "compara cierres de agua y conserva la auditoría al conciliar" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Revisión de cierres")
    company = Company.create!(name: "Agua revisión", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    admin = company.users.create!(name: "Administradora", email_address: "review-admin@test.com", password: "password123", role: "admin")
    driver = company.users.create!(name: "Repartidor", email_address: "review-driver@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Cliente prueba", street: "Mitre", locality: locality)
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    stop = company.stops.create!(customer: customer, delivery_route: route, scheduled_date: Date.current, status: "delivered")
    payload = { status: "delivered", water_delivered_20l: 1, water_delivered_12l: 0, payments: { cash: "5000", transfer: "0" }, recorded_latitude: "-34.1" }
    company.sync_operations.create!(user: driver, stop: stop, action: "close_stop", status: "applied", operation_id: SecureRandom.uuid, payload: payload)
    rejected = company.sync_operations.create!(user: driver, stop: stop, action: "close_stop", status: "rejected", operation_id: SecureRandom.uuid, payload: payload.deep_merge(payments: { cash: "6000" }, recorded_latitude: "-34.2"))

    visit login_path
    fill_in "email_address", with: admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path
    visit admin_sync_operation_path(rejected)
    assert_text "Pendiente de revisión"
    assert_text "Hay diferencias en los importes declarados"
    assert_text "También hay diferencias en otros datos"
    assert_text "$5.000"
    assert_text "$6.000"
    assert_text "Sin evidencias recibidas"
    assert_no_text rejected.operation_id
    page.save_screenshot("tmp/rutahoy-review-pending.png") if ENV["REVIEW_SCREENSHOTS"]
    fill_in "Motivo de la conciliación", with: "Se revisaron los comprobantes"
    click_button "Confirmar conciliación"
    assert_text "Conciliado por Administradora"
    assert_text "Se revisaron los comprobantes"
    assert_no_button "Confirmar conciliación"
    assert_text "Comparación de cierres"
    page.save_screenshot("tmp/rutahoy-review-resolved.png") if ENV["REVIEW_SCREENSHOTS"]
  end
end
