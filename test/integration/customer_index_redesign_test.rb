require "test_helper"

class CustomerIndexRedesignTest < ActionDispatch::IntegrationTest
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Adrogué")
    @company = Company.create!(name: "Agua del Sur", province_name: "Buenos Aires", business_type: "water_delivery",
      water_price_20l: 1000, water_price_12l: 800)
    @admin = @company.users.create!(name: "Admin", email_address: "clientes-redesign@test.com", password: "password123", role: "admin")
    post session_path, params: { email_address: @admin.email_address, password: "password123" }
  end

  test "muestra agenda compacta, saldos y accesos a ficha y cuenta" do
    driver = @company.users.create!(name: "Repartidor Tomás", email_address: "clientes-driver@test.com", password: "password123", role: "driver")
    debt = customer("Deudor", "Mitre", "123", known: true, driver: driver)
    current = customer("Al día", "Belgrano", "45", known: true)
    credit = customer("A favor", "Pellegrini", "67", known: true)
    unknown = customer("Sin apertura", "Alsina", "89")
    [ [ debt, 1250 ], [ credit, -400 ] ].each do |client, amount|
      client.water_account_entries.create!(company: @company, actor: @admin, kind: "opening", amount: amount)
    end
    debt.customer_schedules.create!(company: @company, weekday: Date.current.cwday, starts_on: Date.current, interval_weeks: 1)

    get admin_customers_path
    assert_response :success
    assert_select "table[aria-label='Clientes'] th", text: "Saldo"
    assert_select "table[aria-label='Clientes'] th", text: "Fecha Creación", count: 0
    assert_select "a[href=?]", edit_admin_customer_path(debt), text: "Deudor"
    assert_select "a[href=?]", history_admin_customer_path(debt), text: /\$1\.250 de deuda/
    assert_select "a[href=?]", history_admin_customer_path(current), text: "Al día · $0"
    assert_select "a[href=?]", history_admin_customer_path(credit), text: "$400 a favor"
    assert_select "a[href=?]", history_admin_customer_path(unknown), text: "Por confirmar"
    assert_select "input[name='customer_ids[]']", count: 4
    assert_select "input[aria-label='Seleccionar todos los clientes visibles']", count: 1
    assert_select "[data-controller='dropdown']", count: 1
    assert_includes response.body, "Repartidor Tomás"
    assert_includes response.body, CustomerSchedule::WEEKDAY_SHORT.fetch(Date.current.cwday)
    assert_includes response.body, "Sin reparto recurrente"
    assert_select "a", text: /Importar clientes|Importaciones anteriores|Exportar envases CSV/, count: 0
    assert_select "table", text: /Última compra|Envases:|Cuenta:|Fecha Creación/, count: 0
  end

  test "busca por nombre, calle con altura y localidad; conserva filtros contextuales" do
    customer("Casa Norte", "Mitre", "123", known: true)
    customer("Casa Sur", "Belgrano", "45", known: true)
    get admin_customers_path(q: "Casa Norte")
    assert_select "tbody tr", count: 1
    get admin_customers_path(q: "Mitre 123")
    assert_select "tbody tr", count: 1
    get admin_customers_path(q: "Adrogué")
    assert_select "tbody tr", count: 2
    get admin_customers_path(recurrence: "without", containers: "unknown")
    assert_response :success
    assert_includes response.body, "Filtro aplicado: Sin reparto recurrente · Cantidad inicial desconocida"
    assert_select "a[href=?]", admin_customers_path, text: "Quitar filtro"
    assert_select "select[name='recurrence'], select[name='containers']", count: 0
  end

  test "pagina más de quinientos clientes y protege textos largos" do
    now = Time.current
    rows = 501.times.map do |index|
      { company_id: @company.id, locality_id: @locality.id, name: "Cliente #{index.to_s.rjust(3, '0')}", street: "Calle #{index}",
        street_number: index.to_s, created_at: now, updated_at: now }
    end
    @company.customers.insert_all!(rows)
    long_name = "Cliente " + ("Nombre " * 13)
    long_street = "Avenida " + ("Muy Larga " * 12)
    long = customer(long_name.strip, long_street.strip, "1500", known: true)
    get admin_customers_path
    assert_response :success
    assert_includes response.body, "502 clientes"
    assert_select "tbody tr", count: 20
    assert_select "a", text: "Siguiente"
    get admin_customers_path(q: long_name.strip)
    assert_response :success
    assert_select "a[title=?]", long_name.strip, count: 1
    assert_select "div[title=?]", long.full_street, count: 1
  end

  private

  def customer(name, street, number, known: false, driver: nil)
    @company.customers.create!(name: name, street: street, street_number: number, locality: @locality,
      water_account_opening_known: known, usual_driver: driver)
  end
end
