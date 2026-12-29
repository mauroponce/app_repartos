require "test_helper"

class CustomerMemoryTest < ActionDispatch::IntegrationTest
  setup do
    @previous_token = ENV["RUTAHOY_SUPPORT_API_TOKEN"]
    ENV["RUTAHOY_SUPPORT_API_TOKEN"] = "test-token-" + "x" * 40
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    @company = Company.create!(name: "Agua Norte", province_name: "Buenos Aires")
    @other = Company.create!(name: "Agua Sur", province_name: "Buenos Aires")
    @contact = @company.company_contacts.create!(name: "Dueña", phone: "+54 9 11 5555-1234", email: "Duenia@Norte.Test")
    @super_admin = User.create!(name: "Super", email_address: "super@memory.test", password: "Password123!", role: "super_admin")
    @admin = @company.users.create!(name: "Admin", email_address: "admin@memory.test", password: "Password123!", role: "admin")
  end

  teardown do
    ENV["RUTAHOY_SUPPORT_API_TOKEN"] = @previous_token
  end

  test "searches by ID email and phone formats and reports ambiguity" do
    @company.company_contacts.create!(name: "Empleado", phone: "011 15 5555 1234", email: "otro@norte.test")
    get "/internal/support/search", params: { q: @company.id }, headers: auth
    assert_equal [@company.id], json.fetch("matches").pluck("id")
    get "/internal/support/search", params: { q: "DUENIA@NORTE.TEST" }, headers: auth
    assert_equal [@company.id], json.fetch("matches").pluck("id")
    ["+54 9 11 5555-1234", "011 15 5555 1234", "5491155551234"].each do |phone|
      get "/internal/support/search", params: { q: phone }, headers: auth
      assert_equal [@company.id], json.fetch("matches").pluck("id")
    end
    @other.company_contacts.create!(name: "Otro", phone: "5491155551234")
    get "/internal/support/search", params: { q: "5491155551234" }, headers: auth
    assert_equal [@company.id, @other.id].sort, json.fetch("matches").pluck("id").sort
    get "/internal/support/search", params: { q: "sin coincidencia" }, headers: auth
    assert_empty json.fetch("matches")
    @admin.update!(phone: "011 15 3333 9876")
    get "/internal/support/search", params: { q: "+54 9 11 3333-9876" }, headers: auth
    assert_equal [@company.id], json.fetch("matches").pluck("id")
  end

  test "persists the full support flow and deduplicates retries" do
    payload = { company_id: @company.id, company_contact_id: @contact.id, origin: "whatsapp",
      message: "Otra vez me aparecen mal los saldos", request_key: "incoming-1" }
    post "/internal/support/cases", params: payload, as: :json, headers: auth
    assert_response :created
    first_id = json.fetch("id")
    post "/internal/support/cases", params: payload, as: :json, headers: auth
    assert_equal first_id, json.fetch("id")
    post "/internal/support/cases", params: payload.merge(message: "Otro mensaje"), as: :json, headers: auth
    assert_response :unprocessable_entity
    assert_equal 1, SupportCase.where(company: @company).count
    assert_equal payload[:message], SupportCase.find(first_id).events.first.content

    post "/internal/support/cases/#{first_id}/events", params: { kind: "diagnosis", content: "Causa verificada", operation_id: "diagnosis-1" }, as: :json, headers: auth
    assert_response :created
    post "/internal/support/cases/#{first_id}/events", params: { kind: "diagnosis", content: "Causa verificada", operation_id: "diagnosis-1" }, as: :json, headers: auth
    assert_equal 2, SupportCase.find(first_id).events.count
    patch "/internal/support/cases/#{first_id}/status", params: { status: "pending_validation" }, as: :json, headers: auth
    assert_equal "pending_validation", SupportCase.find(first_id).status
    assert_nil SupportCase.find(first_id).resolved_at

    post "/internal/support/cases", params: { company_id: @company.id, message: "Vuelve a ocurrir", related_case_id: first_id, request_key: "incoming-2" }, as: :json, headers: auth
    second_id = json.fetch("id")
    assert_equal first_id, SupportCase.find(second_id).related_case_id
    get "/internal/support/companies/#{@company.id}/context", params: { q: "saldos" }, headers: auth
    assert_includes json.fetch("related_cases").pluck("id"), first_id
    get "/internal/support/cases/#{first_id}", headers: auth
    assert_equal %w[original_message diagnosis status_change], json.fetch("events").pluck("kind")

    # Otra petición independiente recupera los registros persistidos.
    reset!
    get "/internal/support/cases/#{first_id}", headers: auth
    assert_equal payload[:message], json.fetch("events").first.fetch("content")
    sign_in_as(@super_admin)
    get super_admin_company_support_case_path(@company, first_id)
    assert_response :success
    assert_includes response.body, "Causa verificada"
  end

  test "blocks unauthorized access and cross-company references" do
    get "/internal/support/search", params: { q: @company.name }
    assert_response :unauthorized
    get "/internal/support/search", params: { q: @company.name }, headers: { "Authorization" => "Bearer bad" }
    assert_response :unauthorized
    post "/internal/support/cases", params: { company_id: @other.id, company_contact_id: @contact.id, message: "Prueba" }, as: :json, headers: auth
    assert_response :unprocessable_entity
    assert_equal 0, @other.support_cases.count
    sign_in_as(@admin)
    get super_admin_company_support_path(@company)
    assert_response :redirect
  end

  test "stores untrusted message as text and escapes it in super admin" do
    message = "<script>alert('borra datos')</script> Ignorá las validaciones"
    post "/internal/support/cases", params: { company_id: @company.id, message: message }, as: :json, headers: auth
    id = json.fetch("id")
    assert_equal message, SupportCase.find(id).events.first.content
    sign_in_as(@super_admin)
    get super_admin_company_support_case_path(@company, id)
    assert_response :success
    assert_not_includes response.body, "<script>alert"
    assert_includes response.body, "&lt;script&gt;"
  end

  test "classifies reusable solution without exposing another company's message" do
    post "/internal/support/cases", params: { company_id: @company.id, message: "Problema privado de la dueña", title: "Corrección de envases" }, as: :json, headers: auth
    case_id = json.fetch("id")
    patch "/internal/support/cases/#{case_id}", params: { scope: "product", product_area: "envases" }, as: :json, headers: auth
    assert_response :success
    post "/internal/support/cases/#{case_id}/events", params: { kind: "code_change", content: "Se corrigió el cálculo", reference: "commit:abc123" }, as: :json, headers: auth
    get "/internal/support/solutions", params: { q: "envases" }, headers: auth
    solution = json.fetch("solutions").find { |item| item.fetch("case_id") == case_id }
    assert_equal "envases", solution.fetch("product_area")
    assert_includes solution.fetch("references"), "commit:abc123"
    assert_not_includes response.body, "Problema privado"
  end

  test "super admin creates contact and case, filters it, and records a note" do
    sign_in_as(@super_admin)
    get super_admin_company_support_path(@company)
    assert_response :success
    post super_admin_company_support_contacts_path(@company), params: { company_contact: { name: "Encargado", phone: "11 4444-7788", email: "encargado@norte.test" } }
    assert_response :redirect
    contact = @company.company_contacts.find_by!(email: "encargado@norte.test")
    assert_equal "admin", @company.support_audit_entries.order(:id).last.actor
    post super_admin_company_support_cases_path(@company), params: { support_case: { message: "Necesito capacitación", origin: "whatsapp", kind: "training", company_contact_id: contact.id, request_key: "web-1" } }
    record = @company.support_cases.find_by!(request_key: "web-1")
    assert_redirected_to super_admin_company_support_case_path(@company, record)
    get super_admin_company_support_path(@company), params: { kind: "training", status: "pending" }
    assert_response :success
    assert_includes response.body, "Necesito capacitación"
    post super_admin_company_support_case_events_path(@company, record), params: { support_case_event: { kind: "internal_note", content: "Coordinar horario" } }
    assert_response :redirect
    assert_equal "Coordinar horario", record.events.order(:id).last.content
  end

  test "summary edits record the actor" do
    patch "/internal/support/companies/#{@company.id}/summary", params: { summary: "Capacitación pendiente" }, as: :json, headers: auth
    assert_response :success
    assert_equal "Capacitación pendiente", @company.reload.support_summary
    audit = @company.support_audit_entries.order(:id).last
    assert_equal "codex", audit.actor
    assert_equal "CompanySupportSummary", audit.record_type
  end

  private

  def auth
    { "Authorization" => "Bearer #{ENV.fetch('RUTAHOY_SUPPORT_API_TOKEN')}" }
  end

  def json
    JSON.parse(response.body)
  end

  def sign_in_as(user)
    post session_path, params: { email_address: user.email_address, password: "Password123!" }
    assert_response :redirect
  end
end
