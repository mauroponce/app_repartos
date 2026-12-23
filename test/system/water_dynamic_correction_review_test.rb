require "application_system_test_case"

class WaterDynamicCorrectionReviewTest < ApplicationSystemTestCase
  setup do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Revisión")
    @company = Company.create!(name: "Agua revisión", province_name: "Buenos Aires", business_type: "water_delivery",
      dynamic_delivery_enabled: true, water_price_20l: 1000, water_price_12l: 500)
    @admin = @company.users.create!(name: "Admin", email_address: "review-admin@test.com", password: "password123", role: "admin")
    @driver = @company.users.create!(name: "Chofer", email_address: "review-driver@test.com", password: "password123", role: "driver")
    @customer = @company.customers.create!(name: "Cliente revisión", street: "Mitre", locality: locality, water_account_opening_known: true)
    @route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @type = @company.returnable_container_types.create!(name: "Sifón")
    @soda = @company.products.create!(name: "Soda", price: 700, returnable_container_type: @type)
    @customer.customer_products.create!(company: @company, product: @soda, usual_quantity: 2)
    Water::AdjustBalance.new(customer: @customer, container_type: @type, new_balance: 0, actor: @admin, reason: "Apertura", kind: "initial").call
    @stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: @route,
      water_planned_20l: 1, water_unit_price_20l: 1000, water_unit_price_12l: 500)
    StopProductLines::PrepareAdditional.call(@stop)
    @water = @company.products.find_by!(historical_key: "water_20l")
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid, action: "close_stop",
      payload: { stop_id: @stop.id, payload_version: 3, water_visit_version: @stop.water_visit_version, status: "delivered",
        water_extra_confirmed: true, payments: { cash: "400" }, product_lines: [
          { product_id: @water.id, delivered_quantity: 1, pending_quantity: 0, unit_price: "1000" },
          { product_id: @soda.id, delivered_quantity: 2, pending_quantity: 0, unit_price: "700" }
        ], container_returns: [ { container_type_id: @type.id, quantity: 1 } ] } }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    @operation = result.operation
    @soda.update!(name: "Soda nueva", price: 900)
    visit login_path
    fill_in "email_address", with: @admin.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path admin_planning_path, wait: 20
  end

  test "corrige venta mixta y mantiene cobros en cuenta, repartos y rendición" do
    visit correction_admin_stop_path(@stop)
    assert_text "Precio histórico: $700,00"
    assert_no_text "Soda nueva"
    fill_in "Cantidad corregida · Soda", with: 3
    preview
    within "#correction-preview" do
      assert_text "Venta efectiva anterior: $2.400,00"
      assert_text "Venta corregida: $3.100,00"
      assert_text "Diferencia de venta: $700,00"
      assert_text "Sifón: +1"
    end
    confirm
    assert_text "Corrección registrada"
    assert_text "Correcciones administrativas"
    assert_text "Soda: 2 → 3"
    assert_equal 400, @stop.water_payments.first!.amount
    assert_equal 2700, @customer.reload.water_account_balance
    visit admin_water_account_path(@customer)
    assert_text "+$700"
    visit admin_tracking_path(date: Date.current)
    within "#tracking-stop-#{@stop.id}" do
      assert_text "Soda"
      assert_text "3"
    end
    visit reconciliation_admin_delivery_route_path(@route)
    assert_text "Soda: 3"
    assert_text "Efectivo esperado"
    assert_text "400"
  end

  test "corrige devolución agrupada por envase" do
    visit correction_admin_stop_path(@stop)
    fill_in "Devolución corregida · Sifón (anterior: 1)", with: 2
    preview
    within "#correction-preview" do
      assert_text "Diferencia de venta: $0,00"
      assert_text "Sifón: -1"
    end
    confirm
    assert_text "Devolución de Sifón: 1 → 2"
    assert_equal 0, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
  end

  test "permite cambiar el resultado a sin compra sin modificar el cobro" do
    visit correction_admin_stop_path(@stop)
    fill_in "Cantidad corregida · Bidón de agua de 20 L", with: 0
    fill_in "Cantidad corregida · Soda", with: 0
    fill_in "Devolución corregida · Sifón (anterior: 1)", with: 0
    select "Sin compra", from: "Resultado"
    preview
    within "#correction-preview" do
      assert_text "Venta corregida: $0,00"
      assert_text "Visitado sin compra"
    end
    confirm
    assert_text "Corrección registrada"
    assert_equal "no_purchase", @stop.reload.status
    assert_equal 400, @stop.water_payments.first!.amount
  end

  test "repetir la confirmación no duplica movimientos" do
    visit correction_admin_stop_path(@stop)
    fill_in "Cantidad corregida · Soda", with: 3
    preview
    form = page.evaluate_script(<<~JS)
      (() => { const form = document.querySelector('#correction-preview form');
        return { url: form.action, body: new URLSearchParams(new FormData(form)).toString() }; })()
    JS
    confirm
    assert_text "Corrección registrada"
    result = page.evaluate_async_script(<<~JS, form)
      const data = arguments[0], done = arguments[arguments.length - 1];
      fetch(data.url, { method: 'POST', body: data.body, headers: { 'Content-Type': 'application/x-www-form-urlencoded' } })
        .then(response => done(response.status)).catch(error => done(error.message));
    JS
    assert_equal 200, result
    assert_equal 1, @stop.water_closure_corrections.count
    assert_equal 1, @stop.water_account_entries.where(kind: "adjustment").count
  end

  test "registra dos correcciones sucesivas desde el estado vigente" do
    visit correction_admin_stop_path(@stop)
    fill_in "Cantidad corregida · Soda", with: 3
    preview
    confirm
    assert_text "Corrección registrada"
    assert_text "Cantidad anterior: 3"
    fill_in "Cantidad corregida · Soda", with: 4
    preview
    within "#correction-preview" do
      assert_text "Venta efectiva anterior: $3.100,00"
      assert_text "Diferencia de venta: $700,00"
    end
    confirm
    assert_text "Soda: 3 → 4"
    assert_equal 2, @stop.water_closure_corrections.count
  end

  test "rechaza una versión cambiada antes de confirmar" do
    visit correction_admin_stop_path(@stop)
    fill_in "Cantidad corregida · Soda", with: 3
    preview
    @stop.update_column(:updated_at, 1.minute.from_now)
    confirm
    assert_text "La visita cambió"
    assert_empty @stop.water_closure_corrections
  end

  test "muestra el error de saldo y no aplica cambios parciales" do
    visit correction_admin_stop_path(@stop)
    fill_in "Devolución corregida · Sifón (anterior: 1)", with: 99
    preview
    confirm
    assert_text "saldo inválido"
    assert_field "Devolución corregida · Sifón (anterior: 1)", with: "99"
    assert_empty @stop.water_closure_corrections
    assert_equal 1, @customer.customer_container_balances.find_by!(returnable_container_type: @type).quantity
    assert_equal 400, @stop.water_payments.first!.amount
  end

  test "una visita con reintento queda en revisión" do
    retry_stop = @company.stops.create!(scheduled_date: Date.current + 1, customer: @customer)
    @company.incidents.create!(delivery_route: @route, stop: @stop, rescheduled_stop: retry_stop,
      reported_at: Time.current, scheduled_date: Date.current, status: "in_progress", outcome: "partial",
      category: "visit", cause_name: "Reintento", reported_by_name: @driver.name, reported_by_role: "driver", driver_name: @driver.name)
    visit correction_admin_stop_path(@stop)
    assert_text "reintento vinculado"
    assert_no_button "Ver vista previa"
    assert_empty @stop.water_closure_corrections
  end

  test "conserva acceso a las evidencias originales" do
    evidence = @stop.stop_evidences.new(company: @company, uploaded_by: @driver, kind: "photo",
      operation_id: @operation.operation_id, evidence_uuid: SecureRandom.uuid)
    evidence.file.attach(io: StringIO.new("imagen"), filename: "original.png", content_type: "image/png")
    evidence.save!
    visit correction_admin_stop_path(@stop)
    assert_link "Foto", href: rails_blob_path(evidence.file, disposition: "inline")
  end

  test "corrige una entrega parcial y conserva reintento, cobro y auditorías" do
    setup_partial
    visit correction_admin_stop_path(@partial)
    assert_text "Se actualizará el reintento existente, sin crear otra visita"
    assert_link "Ver reintento", href: edit_admin_stop_path(@retry)
    assert_text "Precio histórico: $1.500,00"
    assert_no_field "Resultado"
    fill_in "Entregado corregido · Soda", with: 2
    fill_in "Pendiente corregido · Soda", with: 3
    preview
    within "#correction-preview" do
      assert_text "Venta efectiva anterior: $4.500,00"
      assert_text "Venta corregida: $3.000,00"
      assert_text "Diferencia de venta: -$1.500,00"
      assert_text "Sifón: -1"
      assert_text "Soda: 3 → 2"
      assert_text "Soda: 2 → 3"
    end
    assert_text "Pendiente corregido: 3"
    form = confirmation_payload
    confirm
    assert_text "Corrección registrada"
    assert_text "Soda pendientes: 2 → 3"
    assert_equal 3, @retry.reload.stop_product_lines.find_by!(product: @soda).planned_quantity
    assert_equal 1500, @retry.stop_product_lines.find_by!(product: @soda).unit_price
    assert_equal 400, @partial.water_payments.first!.amount
    assert_equal "3 Soda", @incident.reload.pending_merchandise_summary
    assert_equal 1, @incident.incident_events.where(kind: "note").count
    assert_equal 200, replay_confirmation(form)
    assert_equal 1, @partial.water_closure_corrections.count
    assert_equal 1, @incident.incident_events.where(kind: "note").count
    incompatible = form.merge("body" => form.fetch("body").sub(/pending_quantities%5B[^&]+%5D=3/, "pending_quantities%5B#{@soda.id}%5D=4"))
    assert_equal 422, replay_confirmation(incompatible)
    assert_equal 1, @partial.water_closure_corrections.count
    products = StopProductLines::IntegrityAudit.call(company: @company)
    %i[missing mismatched delivered_without_price sales_mismatches additional_unpriced].each { |key| assert_empty products.fetch(key), key.to_s }
    ContainerBalances::IntegrityAudit.call(company: @company).each { |key, value| assert_empty value, key.to_s }
  end

  test "rechaza cambios concurrentes del reintento luego de la vista previa" do
    setup_partial
    visit correction_admin_stop_path(@partial)
    fill_in "Entregado corregido · Soda", with: 2
    fill_in "Pendiente corregido · Soda", with: 3
    preview
    @retry.update_column(:updated_at, 1.minute.from_now)
    confirm
    assert_text "El reintento cambió"
    assert_no_text "Vista previa de la corrección"
    assert_empty WaterClosureCorrection.where(stop: @partial)
  end

  test "bloquea reintentos publicados y realizados y cancelar todos los pendientes" do
    setup_partial
    visit correction_admin_stop_path(@partial)
    fill_in "Pendiente corregido · Soda", with: 0
    fill_in "Motivo de la corrección", with: "Recuento de mercadería"
    click_button "Ver vista previa"
    assert_text "El resultado no coincide"
    fill_in "Pendiente corregido · Soda", with: 3
    preview
    route = @company.delivery_routes.create!(scheduled_date: @retry.scheduled_date, driver: @driver, status: "published")
    @retry.update!(delivery_route: route)
    confirm
    assert_text "No se puede corregir esta visita"
    visit correction_admin_stop_path(@partial)
    assert_text "No se puede corregir esta visita"
    assert_no_button "Ver vista previa"
    @retry.update!(delivery_route: nil, status: "delivered")
    visit correction_admin_stop_path(@partial)
    assert_text "No se puede corregir esta visita"
    assert_no_button "Ver vista previa"
    assert_empty WaterClosureCorrection.where(stop: @partial)
  end

  test "planificación muestra previsión de soda y precio congelado" do
    soda_stop = @company.stops.create!(scheduled_date: Date.current, customer: @customer,
      water_unit_price_20l: 1000, water_unit_price_12l: 500)
    StopProductLines::PrepareAdditional.call(soda_stop)
    @soda.update!(price: 1800)
    visit admin_planning_path(date: Date.current)
    assert_text "Soda nueva"
    assert_text "Previsión"
    assert_text "1.800"
    assert_no_text "bidones previstos"
  end

  test "reportes mantienen el repartidor al exportar productos" do
    visit admin_reports_path(from: Date.current, to: Date.current, driver_id: @driver.id)
    assert_text "Visitas atendidas"
    assert_text "Cobros confirmados en ruta"
    assert_text "Transferencias pendientes"
    assert_text "Ventas por producto"
    form = find("form[action*='productos-agua/exportar']")
    assert_equal @driver.id.to_s, form.find("input[name=driver_id]", visible: false).value
    assert_equal "1", form.find("input[name=report_scope]", visible: false).value
  end

  private

  def setup_partial
    @soda.update!(name: "Soda", price: 1500)
    route = @company.delivery_routes.create!(scheduled_date: Date.current, driver: @driver, status: "published")
    @partial = @company.stops.create!(scheduled_date: Date.current, customer: @customer, delivery_route: route,
      water_unit_price_20l: 1000, water_unit_price_12l: 500)
    StopProductLines::PrepareAdditional.call(@partial)
    payload = { stop_id: @partial.id, payload_version: 3, water_visit_version: @partial.water_visit_version,
      status: "partially_delivered", rescheduled_to_date: (Date.current + 1).iso8601, water_extra_confirmed: true,
      payments: { cash: "400" }, product_lines: [ { product_id: @soda.id, delivered_quantity: 3,
        pending_quantity: 2, unit_price: "1500" } ], container_returns: [] }
    result = DriverSync::ProcessOperation.new(user: @driver, params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
    assert_equal "applied", result.operation.status, result.operation.error_message
    @partial.reload
    @incident = @partial.incidents.find_by!(outcome: "partial")
    @retry = @incident.rescheduled_stop
  end

  def confirmation_payload
    page.evaluate_script(<<~JS)
      (() => { const form = document.querySelector('#correction-preview form');
        return { url: form.action, body: new URLSearchParams(new FormData(form)).toString() }; })()
    JS
  end

  def replay_confirmation(form)
    page.evaluate_async_script(<<~JS, form)
      const data = arguments[0], done = arguments[arguments.length - 1];
      fetch(data.url, { method: 'POST', body: data.body, headers: { 'Content-Type': 'application/x-www-form-urlencoded' } })
        .then(response => done(response.status)).catch(error => done(error.message));
    JS
  end

  def preview
    fill_in "Motivo de la corrección", with: "Recuento de mercadería"
    click_button "Ver vista previa"
    assert_text "Vista previa de la corrección"
  end

  def confirm
    accept_confirm { click_button "Confirmar corrección" }
  end
end
