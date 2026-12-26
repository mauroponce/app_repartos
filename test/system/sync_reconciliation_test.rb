require "application_system_test_case"

class SyncReconciliationTest < ApplicationSystemTestCase
  test "sesión vencida conserva operaciones y permite ingresar de nuevo" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Sesión PWA")
    company = Company.create!(name: "Empresa sesión", province_name: "Buenos Aires")
    driver = company.users.create!(name: "Chofer", email_address: "reconcile-session@test.com", password: "password123", role: "driver")
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path driver_today_path
    assert_text "Al día"
    driver.sessions.destroy_all
    operation_id = SecureRandom.uuid
    page.evaluate_async_script <<~JS, route.id, operation_id
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        await OfflineDB.enqueueOperation({ operation_id: arguments[1], action_type: 'start_route', payload: { delivery_route_id: arguments[0] }, created_at: Date.now() });
        window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa').syncNow();
        done();
      });
    JS
    assert_text "La sesión venció", wait: 20
    click_link "Ingresar"
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path driver_today_path
    page.document.synchronize(20) do
      raise Capybara::ElementNotFound unless company.sync_operations.exists?(operation_id: operation_id, status: "applied")
    end
    assert_text "Al día", wait: 20
    assert_equal "applied", company.sync_operations.find_by!(operation_id: operation_id).status
  end

  test "una operación agregada durante la sincronización también se envía" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Cola PWA")
    company = Company.create!(name: "Empresa cola", province_name: "Buenos Aires")
    driver = company.users.create!(name: "Chofer", email_address: "reconcile-queue@test.com", password: "password123", role: "driver")
    route = company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_current_path driver_today_path
    assert_text "Al día"
    first = SecureRandom.uuid
    second = SecureRandom.uuid
    page.evaluate_async_script <<~JS, route.id, first, second
      const done = arguments[arguments.length - 1];
      const [routeId, firstId, secondId] = arguments;
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        const controller = window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa');
        const original = window.fetch;
        let inserted = false;
        window.fetch = async (...args) => {
          if (!inserted && String(args[0]).includes('/sincronizar') && args[1]?.method === 'POST') {
            inserted = true;
            await OfflineDB.enqueueOperation({ operation_id: secondId, action_type: 'start_route', payload: { delivery_route_id: routeId }, created_at: Date.now() });
            controller.syncNow();
          }
          return original(...args);
        };
        await OfflineDB.enqueueOperation({ operation_id: firstId, action_type: 'start_route', payload: { delivery_route_id: routeId }, created_at: Date.now() });
        controller.syncNow();
        done();
      }).catch(e => done(e.message));
    JS
    assert_equal "ok", page.evaluate_async_script(<<~JS, first, second)
      const done = arguments[arguments.length - 1];
      const ids = [arguments[0], arguments[1]];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        for (let i = 0; i < 100; i++) {
          const ops = await OfflineDB.listOperations();
          if (!ops.some(op => ids.includes(op.operation_id))) return done('ok');
          await new Promise(resolve => setTimeout(resolve, 100));
        }
        done('timeout');
      });
    JS
    assert_equal 2, company.sync_operations.where(operation_id: [ first, second ], status: "applied").count
  end

  test "admin concilia un duplicado y el repartidor sincroniza la evidencia y sale" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Conciliación")
    company = Company.create!(name: "Empresa conciliación", province_name: "Buenos Aires")
    admin = company.users.create!(name: "Admin", email_address: "reconcile-admin@test.com", password: "password123", role: "admin")
    driver = company.users.create!(name: "Chofer", email_address: "reconcile-driver@test.com", password: "password123", role: "driver")
    customer = company.customers.create!(name: "Cliente conciliación", street: "Mitre", locality: locality)
    route = company.delivery_routes.create!(scheduled_date: Date.current - 1, driver: driver, status: "published")
    stop = company.stops.create!(customer: customer, delivery_route: route, scheduled_date: route.scheduled_date, amount_to_collect: 5000)
    first = SecureRandom.uuid
    duplicate = SecureRandom.uuid
    payload = { stop_id: stop.id, status: "delivered", collected_amount: "5000", payment_method: "cash" }
    result = DriverSync::ProcessOperation.new(user: driver, params: { operation_id: first, action: "close_stop", payload: payload }).call
    assert_equal "applied", result.operation.status

    Capybara.using_session(:reconcile_driver) do
      visit login_path
      fill_in "email_address", with: driver.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      assert_current_path driver_today_path
      assert_text "Al día"
      enqueue_result = page.evaluate_async_script <<~JS, duplicate, payload.stringify_keys
        const done = arguments[arguments.length - 1];
        import('lib/offline_db').then(async ({ OfflineDB, generateUuid }) => {
          await OfflineDB.enqueueClosure({ operation_id: arguments[0], date: '#{(Date.current - 1).iso8601}', action_type: 'close_stop', payload: arguments[1], created_at: Date.now() },
            [{ evidence_uuid: generateUuid(), operation_id: arguments[0], stop_id: arguments[1].stop_id, kind: 'attachment', filename: 'duplicado.pdf', blob: new Blob(['%PDF prueba'], { type: 'application/pdf' }), created_at: Date.now() }]);
          window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa').syncNow();
          done('ok');
        }).catch(e => done(e.message));
      JS
      assert_equal "ok", enqueue_result
      assert_text "Atención (1)", wait: 20
      click_button "Incidencias"
      assert_text "Cierre rechazado"
      assert_text (Date.current - 1).iso8601
      assert_text "Motivo del rechazo"
      assert_no_button "Reintentar cierre"
    end

    Capybara.using_session(:reconcile_admin) do
      visit login_path
      fill_in "email_address", with: admin.email_address
      fill_in "password", with: "password123"
      click_button "Ingresar"
      assert_current_path admin_planning_path
      visit admin_planning_path(date: route.scheduled_date)
      assert_text "Operaciones del repartidor que requieren atención"
      click_link "Revisar"
      assert_text "Los datos operativos coinciden"
      assert_no_text duplicate
      find("summary", text: "Detalles técnicos").click
      assert_text duplicate
      assert_text first
      fill_in "Motivo de la conciliación", with: "Mismo cierre y cobro"
      click_button "Confirmar conciliación"
      assert_text "Operación conciliada como duplicado"
    end

    Capybara.using_session(:reconcile_driver) do
      find("[data-driver-pwa-target='pendingBadge']").click
      assert_text "Al día", wait: 25
      click_button "Incidencias"
      assert_text "No tenés incidencias pendientes"
      find("summary", text: "Historial de incidencias").click
      assert_text "Cierre conciliado"
      assert_text "Mismo cierre y cobro"
      find("button[title='Cerrar sesión']").click
      assert_current_path login_path
    end
    assert_equal 1, company.sync_operations.where(action: "close_stop", status: "applied").count
    assert_equal 5000, stop.reload.collected_amount.to_i
    assert_equal 1, company.sync_operations.find_by!(operation_id: duplicate).sync_operation_evidences.count
    assert_equal 0, stop.stop_evidences.count
  end
end
