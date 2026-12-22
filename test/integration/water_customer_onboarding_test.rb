require "test_helper"

class WaterCustomerOnboardingTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Alta Agua")
    @company = Company.create!(name: "Alta Agua", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    @admin = @company.users.create!(name: "Admin", email_address: "alta-agua@test.com",
      password: "Password123!", role: "admin")
    post session_path, params: { email_address: @admin.email_address, password: "Password123!" }
  end

  test "new customer confirms zero openings and ignores hidden values" do
    create_customer("Nuevo", water_incorporation: "new", water_containers_status: "known",
      water_initial_20l: "5", water_account_status: "debt", water_opening_amount: "100")
    customer = @company.customers.find_by!(name: "Nuevo")
    assert customer.water_balance_20l_known?
    assert customer.water_balance_12l_known?
    assert customer.water_account_opening_known?
    assert_equal 0, customer.water_balance_20l
    assert_equal 0, customer.water_account_balance
    assert_empty customer.water_container_movements
    assert_empty customer.water_account_entries
  end

  test "existing customer can record known containers and debt or credit" do
    create_customer("Deuda", water_incorporation: "existing", water_containers_status: "known",
      water_initial_20l: "2", water_initial_12l: "1", water_account_status: "debt", water_opening_amount: "1.234,50")
    debtor = @company.customers.find_by!(name: "Deuda")
    assert_equal [ 2, 1 ], [ debtor.water_balance_20l, debtor.water_balance_12l ]
    assert_equal BigDecimal("1234.50"), debtor.water_account_balance
    assert_equal 2, debtor.water_container_movements.count
    assert_equal 1, debtor.water_account_entries.count

    create_customer("Crédito", water_incorporation: "existing", water_containers_status: "none",
      water_account_status: "credit", water_opening_amount: "75,25")
    creditor = @company.customers.find_by!(name: "Crédito")
    assert_equal BigDecimal("-75.25"), creditor.water_account_balance
    assert_empty creditor.water_container_movements
  end

  test "pending openings can be confirmed without fictitious movements" do
    create_customer("Pendiente", water_incorporation: "existing", water_containers_status: "pending",
      water_initial_20l: "invalid", water_account_status: "pending", water_opening_amount: "invalid")
    customer = @company.customers.find_by!(name: "Pendiente")
    assert_not customer.water_balance_20l_known?
    assert_not customer.water_account_opening_known?
    get admin_customers_path
    assert_includes response.body, "Pendiente"
    patch correct_water_balance_admin_customer_path(customer), params: { size_liters: 20, new_balance: 0,
      reason: "Confirmado con el cliente" }
    assert customer.reload.water_balance_20l_known?
    assert_empty customer.water_container_movements
    post admin_confirm_water_account_opening_path(customer), params: { direction: "none", office_request_id: SecureRandom.uuid }
    assert customer.reload.water_account_opening_known?
    assert_empty customer.water_account_entries
  end

  test "pending account with activity is reconciled through one audited adjustment" do
    create_customer("Con actividad", water_incorporation: "existing", water_containers_status: "none",
      water_account_status: "pending")
    customer = @company.customers.find_by!(name: "Con actividad")
    customer.water_account_entries.create!(company: @company, actor: @admin,
      kind: "adjustment", amount: 100, reason: "Movimiento operativo previo")
    request_id = SecureRandom.uuid
    post admin_confirm_water_account_opening_path(customer), params: {
      direction: "debt", amount: "150", office_request_id: request_id
    }
    assert_response :redirect
    assert customer.reload.water_account_opening_known?
    assert_equal BigDecimal("150"), customer.water_account_balance
    assert_equal 2, customer.water_account_entries.count
    assert_equal "adjustment", customer.water_account_entries.order(:id).last.kind
    post admin_confirm_water_account_opening_path(customer), params: {
      direction: "debt", amount: "150", office_request_id: request_id
    }
    assert_equal 2, customer.water_account_entries.count
  end

  test "invalid amount and quantity leave no customer or movement" do
    create_customer("Inválido", water_incorporation: "existing", water_containers_status: "known",
      water_initial_20l: "-1", water_account_status: "debt", water_opening_amount: "100")
    assert_response :unprocessable_entity
    assert_not @company.customers.exists?(name: "Inválido")
    create_customer("Inválido", water_incorporation: "existing", water_containers_status: "known",
      water_initial_20l: "2147483648", water_account_status: "none")
    assert_response :unprocessable_entity
    assert_not @company.customers.exists?(name: "Inválido")
    create_customer("Inválido", water_incorporation: "existing", water_containers_status: "none",
      water_account_status: "debt", water_opening_amount: "1.234")
    assert_response :unprocessable_entity
    assert_not @company.customers.exists?(name: "Inválido")
  end

  test "general company keeps its existing form and ignores water opening options" do
    general = Company.create!(name: "Repartos generales", province_name: "Buenos Aires")
    admin = general.users.create!(name: "General", email_address: "general-onboarding@test.com",
      password: "Password123!", role: "admin")
    delete session_path
    post session_path, params: { email_address: admin.email_address, password: "Password123!" }
    get new_admin_customer_path
    assert_response :success
    assert_not_includes response.body, "Incorporación del cliente"
    create_customer("General", water_incorporation: "existing", water_containers_status: "pending",
      water_account_status: "debt", water_opening_amount: "100")
    assert_response :redirect
    customer = general.customers.find_by!(name: "General")
    assert_empty customer.water_account_entries
  end

  test "opening confirmation cannot reach another company" do
    other = Company.create!(name: "Otra distribuidora", province_name: "Buenos Aires",
      business_type: "water_delivery", water_price_20l: 5000, water_price_12l: 3000)
    foreign = other.customers.create!(name: "Ajeno", street: "Mitre", locality: @locality)
    post admin_confirm_water_account_opening_path(foreign), params: {
      direction: "debt", amount: "100", office_request_id: SecureRandom.uuid
    }
    assert_response :not_found
    assert_not foreign.reload.water_account_opening_known?
    assert_empty foreign.water_account_entries
  end

  private

  def create_customer(name, **opening)
    post admin_customers_path, params: { customer: { name: name, street: "Mitre", locality_id: @locality.id },
      work_mode: "one_off" }.merge(opening)
  end
end
