require "test_helper"

class Imports::CommitWaterWorkbookV2ConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "dos confirmaciones simultáneas de la misma clave devuelven un único lote" do
    locality = Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Banfield")
    company = Company.create!(name: "Agua concurrencia", province_name: "Buenos Aires", business_type: "water_delivery", water_price_20l: 2000, water_price_12l: 1500)
    actor = company.users.create!(name: "Admin", email_address: "v2-concurrency-#{SecureRandom.hex(8)}@example.com", role: "admin", password: "password123")
    row = { row_number: 2, data: { "Código cliente" => "C", "Nombre" => "Casa", "Calle" => "Mitre", "Localidad" => "Banfield" }, routes: [] }
    parsed = Imports::ParseWaterWorkbookV2::Result.new(clients: [ row ], products: [], container_types: [], usual_consumptions: [], opening_containers: [], routes: [], errors: [])
    reference = Imports::ApproveWaterWorkbookV2.new(company: company, parsed: parsed, actor: actor).call.reference
    ready = Queue.new
    start = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          Imports::CommitWaterWorkbookV2.new(company: Company.find(company.id), parsed: parsed, actor: User.find(actor.id),
            import_key: "same", approval_reference: reference).call.id
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    assert_equal 1, threads.map(&:value).uniq.size
    assert_equal 1, company.customers.count
    assert_equal 1, WaterWorkbookV2Import.where(company: company).count
  ensure
    threads&.each(&:join)
    WaterWorkbookV2Opening.where(company: company).delete_all if company&.persisted?
    WaterImportLocation.where(company: company).delete_all if company&.persisted?
    WaterWorkbookV2Import.where(company: company).delete_all if company&.persisted?
    company&.destroy!
    locality&.destroy!
  end
end
