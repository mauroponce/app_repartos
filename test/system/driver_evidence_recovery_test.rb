require "application_system_test_case"

class DriverEvidenceRecoveryTest < ApplicationSystemTestCase
  test "un comprobante rechazado se archiva con motivo y permite cerrar sesión" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Archivos")
    company = Company.create!(name: "Agua archivos", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 600)
    driver = company.users.create!(name: "Chofer", email_address: "driver-evidence-recovery@test.com",
      password: "password123", role: "driver")
    company.delivery_routes.create!(scheduled_date: Date.current, driver: driver, status: "published")
    page.driver.browser.manage.window.resize_to(375, 840)
    visit login_path
    fill_in "email_address", with: driver.email_address
    fill_in "password", with: "password123"
    click_button "Ingresar"
    assert_text "Al día"
    evidence_uuid = SecureRandom.uuid
    page.evaluate_async_script <<~JS, evidence_uuid, Date.current.iso8601
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => {
        await OfflineDB.enqueueEvidence({ evidence_uuid: arguments[0], operation_id: crypto.randomUUID(),
          kind: 'payment_receipt', date: arguments[1], filename: 'comprobante.pdf',
          blob: new Blob(['%PDF prueba'], { type: 'application/pdf' }),
          sync_state: 'rejected', error_message: 'Archivo inválido', created_at: Date.now() });
        await window.Stimulus.getControllerForElementAndIdentifier(document.querySelector('[data-controller="driver-pwa"]'), 'driver-pwa').updatePendingBadge();
        done();
      });
    JS
    assert_text "Atención (1)"
    click_button "Incidencias"
    assert_text "Comprobante rechazado"
    accept_prompt(with: "Archivo ilegible; se conserva el original") { click_button "Descartar con motivo" }
    assert_text "Historial de incidencias"
    page.execute_script("document.querySelector('.driver-issue-history').open = true")
    assert_text "Archivo ilegible; se conserva el original"
    assert_equal 1, page.evaluate_async_script(<<~JS)
      const done = arguments[arguments.length - 1];
      import('lib/offline_db').then(async ({ OfflineDB }) => done((await OfflineDB.listArchivedEvidences()).length));
    JS
    click_button "Cerrar sesión"
    assert_current_path login_path
  end
end
