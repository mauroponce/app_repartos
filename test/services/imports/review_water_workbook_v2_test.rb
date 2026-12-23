require "test_helper"

class Imports::ReviewWaterWorkbookV2Test < ActiveSupport::TestCase
  setup do
    @locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
  end

  test "clasifica clientes, conserva vacíos e informa cambios de dirección" do
    customer = @company.customers.create!(name: "Casa", external_code: "0001", street: "Mitre", locality: @locality, phone: "123",
      latitude: -34.7, longitude: -58.4, location_status: "confirmed", location_manually_confirmed: true)
    result = review(clients: [ client("0001", "Casa", "Otra", "Banfield"), client("0002", "Nuevo", "Calle", "Banfield") ])
    assert_empty result.errors
    assert result.partial?
    assert_not result.confirmable?
    assert_equal [ :update, :create ], result.clients.map { |item| item[:action] }
    item = result.clients.first
    assert_equal customer.id, item[:record_id]
    assert_equal "Mitre", item[:existing][:street]
    assert_equal "Otra", item[:proposed][:street]
    assert_equal "123", item[:effective][:phone]
    assert item[:address_changed]
    assert customer.reload.location_manually_confirmed?
    assert_equal [ -34.7, -58.4 ], customer.coordinates
    assert_equal :unchanged, review(clients: [ client("0001", nil, nil, nil) ]).clients.first[:action]
    assert_equal "0002", result.clients.last[:effective][:external_code]
  end

  test "rechaza clientes incompletos, localidad inválida y posible duplicado sin código" do
    @company.customers.create!(name: "Casa", street: "Mitre", locality: @locality)
    result = review(clients: [ client("001", "Casa", "Mitre", "Banfield"), client("002", nil, nil, "No existe") ])
    assert_equal [ :conflict, :conflict ], result.clients.map { |item| item[:action] }
    assert result.errors.any? { |error| error[:column] == "Código cliente" }
    assert result.errors.any? { |error| error[:column] == "Localidad" }
    assert result.errors.any? { |error| error[:column] == "Nombre" }
  end

  test "resuelve envase nuevo en el lote, precio cero y falso explícitos" do
    result = review(containers: [ container("E01", "Sifón") ], products: [ product("P01", "Soda", "pack", 0, "E01", 6, false) ])
    assert_empty result.errors
    assert_equal :create, result.container_types.first[:action]
    assert_equal :create, result.products.first[:action]
    assert_equal false, result.products.first[:effective][:active]
    assert_equal 0, result.products.first[:effective][:price]
    assert_equal "E01", result.products.first[:effective][:returnable_container_type_code]
    assert_nil result.products.first[:effective][:returnable_container_type_id]
  end

  test "conserva precio y configuración omitidos de producto existente" do
    type = @company.returnable_container_types.create!(name: "Sifón", external_code: "E01")
    existing = @company.products.create!(name: "Soda", external_code: "P01", sale_unit: "pack", price: 1500,
      active: true, returnable_container_type: type, containers_per_unit: 6)
    result = review(products: [ product("P01", nil, nil, nil, nil, nil, false) ])
    assert_empty result.errors
    item = result.products.first
    assert_equal :update, item[:action]
    assert_equal existing.id, item[:record_id]
    assert_equal 1500, item[:effective][:price]
    assert_equal type.id, item[:effective][:returnable_container_type_id]
    assert_equal 6, item[:effective][:containers_per_unit]
    assert_equal false, item[:effective][:active]
    assert_equal :unchanged, review(products: [ product("P01", nil, nil, nil, nil, nil, nil) ]).products.first[:action]
  end

  test "bloquea precio faltante, envases parciales e identidad no resuelta" do
    result = review(containers: [ container("E", "Envase") ], products: [ product("1", "Nuevo", "unit", nil, nil, nil, true),
      product("2", "Otro", "unit", 1, "E", nil, true), product("3", "Otro más", "unit", 1, nil, 2, true),
      product("4", "Otro", "unit", 1, "NO", 1, true) ])
    assert_equal [ :conflict, :conflict, :conflict, :conflict ], result.products.map { |item| item[:action] }
    assert result.errors.any? { |error| error[:column] == "Precio en ARS" }
    assert result.errors.any? { |error| error[:column] == "Envases por unidad de venta" }
    assert result.errors.any? { |error| error[:column] == "Código tipo de envase" }
  end

  test "vincula explícitamente históricos sin código y bloquea identidades divergentes" do
    historical_type = @company.returnable_container_types.find_by!(historical_key: "water_20l")
    historical = @company.products.find_by!(historical_key: "water_20l")
    rows = [ container("E20", "Bidón", "water_20l") ]
    products = [ product("P20", "Agua", "unit", 2000, "E20", 1, true, "water_20l") ]
    result = review(containers: rows, products: products)
    assert_empty result.errors
    assert_equal historical_type.id, result.container_types.first[:record_id]
    assert_equal historical.id, result.products.first[:record_id]
    assert result.container_types.first[:explicit_code_binding]
    assert result.products.first[:explicit_code_binding]
    assert_equal :update, result.products.first[:action]
    other = @company.products.create!(external_code: "P20", name: "Otro", sale_unit: "unit", price: 1)
    result = review(containers: rows, products: products)
    assert_equal :conflict, result.products.first[:action]
    assert_equal other.id, result.products.first[:record_id]
    historical_type.update!(external_code: "DISTINTO")
    assert_equal :conflict, review(containers: rows).container_types.first[:action]
  end

  test "rechaza cambios incompatibles con la configuración histórica" do
    result = review(containers: [ container("E20", nil, "water_20l") ],
      products: [ product("P20", nil, "unit", 9999, "E20", 1, true, "water_20l") ])
    assert_equal :conflict, result.products.first[:action]
    assert result.errors.any? { |error| error[:column] == "Identidad histórica" }
  end

  test "bloquea coincidencias sin código y aísla empresas" do
    @company.returnable_container_types.create!(name: "Sifón")
    @company.products.create!(name: "Soda", sale_unit: "unit", price: 50)
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    other.customers.create!(name: "Otro", external_code: "0001", street: "Calle", locality: @locality)
    result = review(clients: [ client("0001", "Uno", "Calle", "Banfield") ],
      containers: [ container("E", "Sifón") ], products: [ product("P", "Soda", "unit", 1, nil, nil, true) ])
    assert_equal :create, result.clients.first[:action]
    assert_equal :conflict, result.container_types.first[:action]
    assert_equal :conflict, result.products.first[:action]
    result = Imports::ReviewWaterWorkbookV2.new(company: Company.create!(name: "General", province_name: "Buenos Aires"), parsed: parsed).call
    assert result.errors.any? { |error| error[:column] == "Empresa" }
  end

  test "bloquea identidad ambigua sin altura y filas repetidas con códigos distintos" do
    @company.customers.create!(name: "Casa", street: "Mitre", street_number: "10", locality: @locality)
    result = review(clients: [ client("A", "Casa", "Mitre", "Banfield") ])
    assert_equal :conflict, result.clients.first[:action]
    result = review(clients: [ client("B", "Otra", "Calle", "Banfield"), client("C", "Otra", "Calle", "Banfield") ])
    assert_equal [ :conflict, :conflict ], result.clients.map { |item| item[:action] }
  end

  test "los códigos de catálogo de otra empresa no identifican registros" do
    other = Company.create!(name: "Otra", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    other.returnable_container_types.create!(external_code: "E01", name: "Otro envase")
    other.products.create!(external_code: "P01", name: "Otro producto", sale_unit: "unit", price: 10)
    result = review(containers: [ container("E01", "Sifón") ], products: [ product("P01", "Soda", "unit", 1, "E01", 1, true) ])
    assert_empty result.errors
    assert_equal :create, result.container_types.first[:action]
    assert_equal :create, result.products.first[:action]
  end

  test "códigos externos son opcionales, únicos por empresa y conservan ceros" do
    first = @company.products.create!(external_code: "0001", name: "Uno", sale_unit: "unit", price: 1)
    assert_equal "0001", first.reload.external_code
    assert_not @company.products.new(external_code: "0001", name: "Otro", sale_unit: "unit", price: 1).valid?
    @company.returnable_container_types.create!(external_code: "0001", name: "Uno")
    assert_not @company.returnable_container_types.new(external_code: "0001", name: "Otro").valid?
    assert @company.returnable_container_types.new(name: "Sin código").valid?
    other = Company.create!(name: "Otra", province_name: "Buenos Aires")
    assert other.products.new(external_code: "0001", name: "Otro", sale_unit: "unit", price: 1).valid?
  end

  test "los índices también impiden códigos duplicados al saltear validaciones" do
    @company.products.create!(external_code: "001", name: "Uno", sale_unit: "unit", price: 1)
    assert_raises(ActiveRecord::RecordNotUnique) do
      Product.transaction(requires_new: true) do
        Product.insert_all!([ { company_id: @company.id, external_code: "001", name: "Dos", sale_unit: "unit", price: 1 } ])
      end
    end
    @company.returnable_container_types.create!(external_code: "001", name: "Uno")
    assert_raises(ActiveRecord::RecordNotUnique) do
      ReturnableContainerType.transaction(requires_new: true) do
        ReturnableContainerType.insert_all!([ { company_id: @company.id, external_code: "001", name: "Dos" } ])
      end
    end
  end

  test "errores del parser bloquean revisión y códigos duplicados" do
    errors = [ { sheet: "PRODUCTOS", row: 2, column: "Código producto", value: "1", message: "Código duplicado." } ]
    result = Imports::ReviewWaterWorkbookV2.new(company: @company, parsed: parsed(errors: errors)).call
    assert_equal errors, result.errors
    assert_empty result.rows
    assert_not result.confirmable?
  end

  test "revisa archivo de 300 clientes sin escrituras ni consultas externas" do
    path = Rails.root.join("test/fixtures/files/agua_v2_300.xlsx")
    workbook = File.open(path, "rb") { |io| Imports::ParseWaterWorkbookV2.new(io: io).call }
    assert_empty workbook.errors
    writes = []
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      writes << payload[:sql] if payload[:sql].match?(/\A\s*(INSERT|UPDATE|DELETE|TRUNCATE)\b/i)
    end
    geocoding_calls = []
    client_class = Geocoding::LocationiqClient
    trace = TracePoint.new(:call, :c_call) do |event|
      geocoding_calls << event.method_id if event.self.equal?(client_class) && event.method_id == :new
    end
    result = trace.enable { Imports::ReviewWaterWorkbookV2.new(company: @company, parsed: workbook).call }
    assert_empty geocoding_calls
    assert_empty writes
    assert_empty result.errors
    assert_equal 300, result.clients.size
    assert_equal 300, result.clients.count { |row| row[:action] == :create }
    assert_equal "00001", result.clients.first[:effective][:external_code]
  ensure
    ActiveSupport::Notifications.unsubscribe(subscription) if subscription
  end

  private

  def row(data)
    { row_number: 2, data: data, routes: [] }
  end

  def client(code, name, street, locality)
    row("Código cliente" => code, "Nombre" => name, "Calle" => street, "Localidad" => locality)
  end

  def container(code, name, historical = nil)
    row("Código tipo de envase" => code, "Nombre" => name, "Identidad histórica" => historical)
  end

  def product(code, name, unit, price, type, count, active, historical = nil)
    row("Código producto" => code, "Nombre" => name, "Unidad de venta" => unit, "Precio en ARS" => price,
      "Código tipo de envase" => type, "Envases por unidad de venta" => count, "Activo" => active, "Identidad histórica" => historical)
  end

  def parsed(clients: [], products: [], containers: [], errors: [])
    Imports::ParseWaterWorkbookV2::Result.new(clients: clients, products: products, container_types: containers,
      usual_consumptions: [], opening_containers: [], routes: [], errors: errors)
  end

  def review(**args)
    Imports::ReviewWaterWorkbookV2.new(company: @company, parsed: parsed(**args)).call
  end
end
