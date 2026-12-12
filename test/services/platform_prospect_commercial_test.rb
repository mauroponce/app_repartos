require "test_helper"

class PlatformProspectCommercialTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "simultaneous confirmation creates one sale and one activity" do
    admin = PlatformAdmin.create!(name: "Operador concurrente", email_address: "concurrent-platform@test.invalid", password: "Platform-test-2026")
    company = Company.create!(name: "Empresa sintética concurrente", province: "Buenos Aires", time_zone: "America/Argentina/Buenos_Aires")
    prospect = PlatformProspect.create!(name: "Prospecto concurrente", company: company)
    ready = Queue.new
    start = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          PlatformProspectCommercial.new(PlatformProspect.find(prospect.id), admin: admin)
            .confirm!(price: 180, currency: "USD", date: Date.current.iso8601)
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    assert_equal [ false, true ], threads.map(&:value).sort_by { |value| value ? 1 : 0 }
    assert_equal 1, prospect.activities.where(kind: "sale_confirmed").count
    assert_equal 180, prospect.reload.contracted_monthly_price
  ensure
    threads&.each { |thread| thread.kill if thread.alive? }
    prospect&.destroy!
    company&.destroy!
    admin&.destroy!
  end

  test "simultaneous prospect registration creates one company and principal" do
    admin = PlatformAdmin.create!(name: "Operador de altas", email_address: "concurrent-registration@test.invalid", password: "Platform-test-2026")
    prospect = PlatformProspect.create!(name: "Alta concurrente")
    ready = Queue.new
    start = Queue.new
    threads = 2.times.map do |index|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          registration = PlatformCompanyRegistration.new(name: "Empresa concurrente", province: "Buenos Aires",
            time_zone: "America/Argentina/Buenos_Aires", administrator_name: "Admin",
            administrator_email: "admin-#{index}@concurrent.test", password: "Company-test-2026")
          ready << true
          start.pop
          PlatformProspectCompanyRegistration.new(prospect: PlatformProspect.find(prospect.id), registration: registration, admin: admin).call!
        end
      rescue PlatformProspectCompanyRegistration::AlreadyLinked
        :already_linked
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    results = threads.map(&:value)
    assert_equal 1, results.count(:already_linked)
    assert_equal 1, results.count { |result| result.is_a?(Company) }
    assert_equal 1, prospect.activities.where(kind: "conversion").count
    company = prospect.reload.company
    assert company.primary_administrator
    assert_equal 1, company.users.count
  ensure
    threads&.each { |thread| thread.kill if thread.alive? }
    prospect&.destroy!
    if company
      company.update!(primary_administrator: nil)
      company.users.destroy_all
      company.destroy!
    end
    admin&.destroy!
  end
end
