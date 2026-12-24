require "test_helper"

class SuperAdminWaterImportLocationsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    @super = User.create!(name: "Operador", email_address: "geo-integration@test.local", role: "super_admin", password: "password123")
    @admin = @company.users.create!(name: "Admin", email_address: "geo-admin@test.local", role: "admin", password: "password123")
    @audit = WaterWorkbookV2Import.create!(company: @company, actor: @super, import_key: SecureRandom.uuid, content_digest: "content", review_digest: "review", reference_date: Date.current, confirmed_at: Time.current)
    @customer = @company.customers.create!(name: "Casa", street: "Mitre", street_number: "123", locality: @locality)
    @entry = @audit.water_import_locations.create!(company: @company, customer: @customer, address_snapshot: WaterImportLocation.address_for(@customer), status: "exact", latitude: -34.7, longitude: -58.4, found_address: "Mitre 123, Banfield")
    post session_path, params: { email_address: @super.email_address, password: "password123" }
  end

  test "encola búsqueda y confirma solo coincidencias exactas revisadas" do
    get super_admin_company_water_import_location_path(@company, @audit)
    assert_response :success
    assert_match(/Mitre 123/, response.body)
    assert_enqueued_with(job: WaterImportGeocodingJob, args: [ @audit.id ]) do
      post search_super_admin_company_water_import_location_path(@company, @audit)
    end
    post confirm_super_admin_company_water_import_location_path(@company, @audit), params: { location_ids: [ @entry.id ] }
    assert_equal "confirmed", @entry.reload.status
    assert_equal @super, @entry.confirmed_by
    assert @customer.reload.location_manually_confirmed?
    assert_equal(-34.7, @customer.latitude.to_f)
    post confirm_super_admin_company_water_import_location_path(@company, @audit), params: { location_ids: [ @entry.id ] }
    assert_equal "confirmed", @entry.reload.status
  end

  test "rechaza resultados ambiguos y domicilios modificados" do
    @entry.update!(status: "review")
    post confirm_super_admin_company_water_import_location_path(@company, @audit), params: { location_ids: [ @entry.id ] }
    assert_equal "unlocated", @customer.reload.location_status
    @entry.update!(status: "exact")
    @customer.update!(street: "Nueva")
    post confirm_super_admin_company_water_import_location_path(@company, @audit), params: { location_ids: [ @entry.id ] }
    assert_equal "unlocated", @customer.reload.location_status
    assert_equal "exact", @entry.reload.status
  end

  test "impide acceso entre empresas y a administradores" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 1000, water_price_12l: 800)
    get super_admin_company_water_import_location_path(other, @audit)
    assert_response :not_found
    delete session_path
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
    post search_super_admin_company_water_import_location_path(@company, @audit)
    assert_response :redirect
    assert_equal "exact", @entry.reload.status
  end

  test "una ubicación aproximada solo se confirma individualmente en el mapa" do
    @entry.update!(status: "review")
    get super_admin_company_water_import_location_path(@company, @audit)
    assert_select "a[href=?]", "#revision-#{@entry.id}", text: "Revisar mapa"
    post confirm_manual_super_admin_company_water_import_location_path(@company, @audit),
      params: { location_id: @entry.id, latitude: "-34.71", longitude: "-58.41" }
    assert_equal "unlocated", @customer.reload.location_status
    post confirm_manual_super_admin_company_water_import_location_path(@company, @audit),
      params: { location_id: @entry.id, latitude: "-34.71", longitude: "-58.41", confirm_location: "1" }
    assert_equal "confirmed", @entry.reload.status
    assert_equal @super, @entry.confirmed_by
    assert_in_delta(-34.71, @customer.reload.latitude.to_f, 0.000001)
  end
end
