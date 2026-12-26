require "application_system_test_case"
require "tempfile"
require "timeout"

class OperationalFlowsTest < ApplicationSystemTestCase
  setup do
    @date = Date.current
    @locality = Locality.create!(georef_id: "system-#{SecureRandom.hex(6)}", province_code: "AR-B",
      province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Distribuidora sistema", province_name: "Buenos Aires")
    @admin = @company.users.create!(name: "Mara Admin", email_address: "admin-#{SecureRandom.hex(6)}@example.test",
      password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Diego Repartidor", email_address: "driver-#{SecureRandom.hex(6)}@example.test",
      password: "password123", role: "driver")
    @vehicle = @company.vehicles.create!(name: "Furgón de pruebas", vehicle_type: "van", status: "active")
    @driver.update!(usual_vehicle: @vehicle)
    @customer = @company.customers.create!(name: "Almacén Norte", external_code: "C-100", street: "Mitre",
      street_number: "100", locality: @locality, latitude: -34.74, longitude: -58.40,
      location_status: "confirmed")
  end

  test "administración importa y asigna dos remitos a una visita que el repartidor cierra con cobro y rinde" do
    login_as @admin
    route = create_route_in_browser

    Tempfile.create([ "entregas-", ".csv" ]) do |file|
      file.write("Código entrega;Código cliente;Número remito;Fecha entrega;Bultos;Importe a cobrar\n")
      file.write("E-101;C-100;R-101;#{@date.strftime('%d/%m/%Y')};2;100,00\n")
      file.write("E-102;C-100;R-102;#{@date.strftime('%d/%m/%Y')};1;50,00\n")
      file.flush
      visit new_admin_delivery_import_path
      attach_file "file", file.path
      click_button "Revisar planilla"
      assert_text "2 válidas"
      click_button "Confirmar importación"
    end

    assert_current_path admin_deliveries_path(date: @date)
    assert_equal 2, @company.deliveries.count
    assert_equal 1, @company.stops.for_date(@date).count
    assert_text "R-101"
    assert_text "R-102"
    within "form[action='#{bulk_assign_admin_deliveries_path(date: @date)}']" do
      find(".rh-cselect-trigger", text: "Elegí recorrido").click
    end
    find(".rh-cselect-option", text: route.display_name).click
    all("input[name='delivery_ids[]']").each(&:check)
    click_button "Asignar", exact: true
    assert_text "Se asignaron 2 entregas en 1 parada(s)"
    assert_equal route.id, @company.stops.for_date(@date).sole.reload.delivery_route_id

    visit admin_planning_path(date: @date, tab: "driver", route_id: route.id)
    click_button "Publicar", exact: true
    assert_text "Ruta publicada"
    assert_equal "published", route.reload.status

    switch_account @driver
    visit driver_today_path(date: @date)
    open_driver_visit "Almacén Norte"
    assert_text "2 entregas"
    click_button "Volver"
    click_button "Iniciar ruta"
    open_driver_visit "Almacén Norte"
    click_button "Cerrar parada"
    within "dialog[open]" do
      fill_in "Cobrado ($)", with: "150"
      choose_native_select "[data-driver-pwa-target='paymentMethod']", "cash"
      fill_in "Recibió (opcional)", with: "Lucía"
      fill_in "Observaciones", with: "Cobro completo"
      click_button "Guardar cierre"
    end
    assert_no_selector "dialog[open]"
    check "Ver realizadas"
    open_driver_visit "Almacén Norte"
    assert_text "Entregado"
    assert_no_text "Sin confirmar"
    assert_text "Al día"
    stop = @company.stops.for_date(@date).sole
    wait_for_stop_status stop, "delivered"
    assert_equal BigDecimal("150"), stop.collected_amount
    assert_equal "cash", stop.payment_method
    assert_equal "completed", route.reload.status

    switch_account @admin
    visit admin_history_path(route_id: route.id)
    within "#history-selected-route" do
      assert_text "Cobranza rendida"
      assert_text "Efectivo"
      assert_text "R-101"
      assert_text "R-102"
    end
    visit admin_deliveries_path(date: @date)
    assert_link "Exportar visitas y cobros CSV", href: export_admin_deliveries_path(from: @date, to: @date, view: "visits")
  end

  test "reprogramar una entrega conserva la visita original y crea una nueva visita pendiente" do
    login_as @admin
    route = create_route_in_browser
    stop = @company.stops.create!(customer: @customer, scheduled_date: @date,
      delivery_route: route, position: 1, amount_to_collect: 80, remito_number: "R-REPRO")
    @company.deliveries.create!(customer: @customer, stop: stop, scheduled_date: @date,
      external_code: "E-REPRO", remito_number: "R-REPRO", amount_to_collect: 80)
    visit admin_planning_path(date: @date, tab: "driver", route_id: route.id)
    click_button "Publicar", exact: true

    switch_account @driver
    visit driver_today_path(date: @date)
    open_driver_visit "Almacén Norte"
    assert_text "R-REPRO"
    click_button "Volver"
    click_button "Iniciar ruta"
    open_driver_visit "Almacén Norte"
    click_button "Cerrar parada"
    within "dialog[open]" do
      choose_native_select "[data-driver-pwa-target='statusInput']", "rescheduled"
      set_native_input "[data-driver-pwa-target='rescheduleDate']", (@date + 1.day).iso8601
      choose_native_select "[data-driver-pwa-target='failureReason']", "closed"
      click_button "Guardar cierre"
    end
    assert_no_selector "dialog[open]"
    check "Ver realizadas"
    open_driver_visit "Almacén Norte"
    assert_text "Reprogramado"
    assert_no_text "Sin confirmar"
    assert_text "Al día"
    wait_for_stop_status stop, "rescheduled"
    delivery = @company.deliveries.find_by!(external_code: "E-REPRO")
    assert_equal @date + 1.day, delivery.reload.stop.scheduled_date
    assert_equal "pending", delivery.stop.status
    assert_equal [ stop.id, delivery.stop.id ], delivery.visits_in_order.pluck(:id)

    switch_account @admin
    visit admin_history_path(route_id: route.id)
    within "#history-selected-route" do
      assert_text "Reprogramada para"
      assert_text (@date + 1.day).strftime("%d/%m/%Y")
    end
  end

  test "un cierre no entregado registra el motivo y aparece en la rendición" do
    login_as @admin
    route = create_route_in_browser
    stop = @company.stops.create!(customer: @customer, scheduled_date: @date,
      delivery_route: route, position: 1, remito_number: "R-FALLIDA")
    visit admin_planning_path(date: @date, tab: "driver", route_id: route.id)
    click_button "Publicar", exact: true

    switch_account @driver
    visit driver_today_path(date: @date)
    click_button "Iniciar ruta"
    open_driver_visit "Almacén Norte"
    click_button "Cerrar parada"
    within "dialog[open]" do
      choose_native_select "[data-driver-pwa-target='statusInput']", "not_delivered"
      choose_native_select "[data-driver-pwa-target='failureReason']", "absent"
      fill_in "Observaciones", with: "No atendieron el timbre"
      click_button "Guardar cierre"
    end
    assert_no_selector "dialog[open]"
    check "Ver realizadas"
    open_driver_visit "Almacén Norte"
    assert_text "No entregado"
    assert_no_text "Sin confirmar"
    assert_text "Al día"
    wait_for_stop_status stop, "not_delivered"
    assert_equal "absent", stop.failure_reason
    assert_nil stop.collected_amount

    switch_account @admin
    visit admin_history_path(route_id: route.id)
    within "#history-selected-route" do
      assert_text "Ausente / No atiende"
      assert_text "No atendieron el timbre"
    end
  end

  test "los selectores de cobro y motivo vuelven al valor inicial al abrir otra visita" do
    route = @company.delivery_routes.create!(scheduled_date: @date, driver: @driver, status: "published")
    @company.stops.create!(customer: @customer, scheduled_date: @date, delivery_route: route)
    login_as @driver
    open_driver_visit "Almacén Norte"
    click_button "Cerrar parada"
    within "dialog[open]" do
      result = find("[data-driver-pwa-target='statusInput']", visible: :all)
      result.sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "No entregado").click
      reason = find("[data-driver-pwa-target='failureReason']", visible: :all)
      reason.sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "Otro motivo").click
      payment = find("[data-driver-pwa-target='paymentMethod']", visible: :all)
      payment.sibling(".rh-cselect-trigger").click
      find(".rh-cselect-option", text: "Transferencia").click
      first("button[data-action='driver-pwa#closeModal']").click
    end
    click_button "Volver"
    open_driver_visit "Almacén Norte"
    click_button "Cerrar parada"
    within "dialog[open]" do
      result = find("[data-driver-pwa-target='statusInput']", visible: :all)
      payment = find("[data-driver-pwa-target='paymentMethod']", visible: :all)
      reason = find("[data-driver-pwa-target='failureReason']", visible: :all)
      assert_equal "delivered", result.value
      assert_equal "Entregado", result.sibling(".rh-cselect-trigger").text
      assert_equal "", payment.value
      assert_equal "Elegir medio", payment.sibling(".rh-cselect-trigger").text
      assert_equal "absent", reason.value
      assert_equal "Ausente / No atiende", reason.sibling(".rh-cselect-trigger", visible: :all).text(:all)
    end
  end

  private

  def login_as(user)
    visit root_path
    page.execute_script("document.querySelector('form').dataset.turbo = 'false'")
    fill_in "Correo electrónico", with: user.email_address
    fill_in "Contraseña", with: "password123"
    click_button "Ingresar"
    if user.admin?
      assert_selector "h1", text: "Repartos"
    else
      assert_selector "[data-controller='driver-pwa']"
    end
  end

  def switch_account(user)
    page.driver.browser.manage.delete_all_cookies
    login_as user
  end

  def create_route_in_browser
    visit admin_planning_path(date: @date, tab: "driver", driver_id: @driver.id)
    click_button "Crear ruta para #{@driver.name}"
    assert_text "Ruta borrador creada"
    route = @company.delivery_routes.for_date(@date).find_by!(driver: @driver)
    assert_equal @vehicle.id, route.vehicle_id
    route
  end

  def choose_native_select(selector, value)
    page.execute_script("const select = document.querySelector(arguments[0]); select.value = arguments[1]; select.dispatchEvent(new Event('change', { bubbles: true }));", selector, value)
  end

  def set_native_input(selector, value)
    page.execute_script("const input = document.querySelector(arguments[0]); input.value = arguments[1]; input.dispatchEvent(new Event('input', { bubbles: true })); input.dispatchEvent(new Event('change', { bubbles: true }));", selector, value)
  end

  def wait_for_stop_status(stop, status)
    Timeout.timeout(10) { sleep 0.1 until stop.reload.status == status }
    assert_equal status, stop.status
  end
end
