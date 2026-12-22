require "test_helper"

class LocalitiesAndOnboardingTest < ActionDispatch::IntegrationTest
  setup do
    @lomas = Locality.create!(georef_id: "1", province_code: "AR-B", province_name: "Buenos Aires", department_name: "Lomas de Zamora", name: "Lomas de Zamora")
    @palermo = Locality.create!(georef_id: "2", province_code: "AR-C", province_name: "Ciudad Autónoma de Buenos Aires", department_name: "Comuna 14", name: "Palermo")
    @cordoba = Locality.create!(georef_id: "3", province_code: "AR-X", province_name: "Córdoba", department_name: "Capital", name: "Córdoba")
    @super_admin = User.create!(name: "Super", email_address: "super@rutahoy.test", password: "password123", role: "super_admin")
  end

  test "el endpoint de localidades exige login y filtra por provincia" do
    get localities_path(province: "Buenos Aires")
    assert_response :unauthorized

    sign_in_as(@super_admin)
    get localities_path(province: "Buenos Aires")
    assert_response :success
    assert_equal [ @lomas.id ], response.parsed_body.map { |l| l["id"] }
  end

  test "alta mínima de empresa: depósito + admin, con defaults de ruteo" do
    sign_in_as(@super_admin)
    get new_super_admin_company_path
    assert_response :success
    assert_select "select#company_depot_locality_id[data-locality-select-target=locality]"
    assert_select "input[name='company[default_service_minutes]']", count: 0

    assert_difference -> { Company.count } => 1, -> { User.where(role: "admin").count } => 1 do
      post super_admin_companies_path, params: {
        company: { name: "Distribuidora Sur", province_name: "Buenos Aires", depot_street: "Av. Meeks", depot_street_number: "500", depot_locality_id: @lomas.id,
                   default_service_minutes: 99 },
        admin: { name: "Owner", email_address: "owner@sur.test", password: "password123" }
      }
    end
    assert_redirected_to super_admin_companies_path

    company = Company.order(:id).last
    assert_equal @lomas, company.depot_locality
    assert_equal "08:00", company.default_departure_time
    assert_equal 10, company.default_service_minutes # no se acepta en el alta
    assert company.return_to_depot?
    assert_not company.depot_location_confirmed?

    get edit_super_admin_company_path(company)
    assert_response :success

    admin = company.admins.first
    admin.update!(password: "password123")
    sign_in_as(admin)
    get admin_settings_path
    assert_response :success
    get new_admin_customer_path
    assert_response :success
    assert_select "select#customer_province option", count: 2 # AMBA: CABA + Buenos Aires
  end

  test "rechaza el alta sin depósito o con localidad de otra provincia" do
    sign_in_as(@super_admin)

    assert_no_difference -> { Company.count } do
      post super_admin_companies_path, params: {
        company: { name: "Sin Depósito", province_name: "Buenos Aires" },
        admin: { name: "Owner", email_address: "owner1@test.test" }
      }
    end
    assert_response :unprocessable_entity

    assert_no_difference -> { Company.count } do
      post super_admin_companies_path, params: {
        company: { name: "Mal", province_name: "Buenos Aires", depot_street: "Colón", depot_locality_id: @cordoba.id },
        admin: { name: "Owner", email_address: "owner2@test.test" }
      }
    end
    assert_response :unprocessable_entity
  end

  test "perfil agua sólo se puede dar de alta al habilitarlo y conserva el tipo" do
    sign_in_as(@super_admin)
    attrs = { name: "Agua Sur", province_name: "Buenos Aires", depot_street: "Mitre",
      depot_locality_id: @lomas.id, business_type: "water_delivery",
      water_20l_enabled: "1", water_12l_enabled: "0", water_price_20l: "5000" }
    admin = { name: "Owner", email_address: "agua-owner@test.test", password: "password123" }

    assert_no_difference -> { Company.count } do
      post super_admin_companies_path, params: { company: attrs, admin: admin }
    end
    assert_response :not_found

    previous = ENV["WATER_DELIVERY_PROFILE_ENABLED"]
    ENV["WATER_DELIVERY_PROFILE_ENABLED"] = "1"
    get new_super_admin_company_path
    assert_response :success
    assert_select "select#company_business_type"
    assert_difference -> { Company.count } => 1 do
      post super_admin_companies_path, params: { company: attrs, admin: admin }
    end
    company = Company.find_by!(name: "Agua Sur")
    assert company.water_delivery?
    assert_equal [20], company.water_sizes
    assert_equal 0, company.customers.count
    patch super_admin_company_path(company), params: { company: { business_type: "general_delivery" } }
    assert_response :unprocessable_entity
    assert company.reload.water_delivery?
  ensure
    ENV["WATER_DELIVERY_PROFILE_ENABLED"] = previous
  end

  test "empresa AMBA acepta clientes de CABA y Buenos Aires, pero no de otras provincias" do
    company = Company.create!(name: "AMBA SA", province_name: "Buenos Aires")
    assert company.customers.new(name: "Bar", street: "Honduras", locality: @palermo).valid?
    assert company.customers.new(name: "Kiosco", street: "Laprida", locality: @lomas).valid?
    assert_not company.customers.new(name: "Lejos", street: "Colón", locality: @cordoba).valid?

    cordobesa = Company.create!(name: "Córdoba SA", province_name: "Córdoba")
    assert_not cordobesa.customers.new(name: "Bar", street: "Honduras", locality: @palermo).valid?
  end

  private

  def sign_in_as(user)
    post session_path, params: { email_address: user.email_address, password: "password123" }
  end
end
