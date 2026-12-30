require "test_helper"

class PrepareDeliveryDayJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "programa la empresa dos horas y media antes de su salida local" do
    Locality.create!(province_code: "AR-B", province_name: "Buenos Aires", name: "Lomas de Zamora")
    company = Company.create!(name: "Jornada programada", province_name: "Buenos Aires",
      time_zone: "America/Argentina/Buenos_Aires", default_departure_time: "08:00")
    local_time = Time.find_zone!(company.time_zone).local(2026, 12, 30, 5, 30)

    travel_to local_time do
      assert_enqueued_with(job: PrepareDeliveryDayJob, args: [ company.id, "2026-12-30" ]) do
        PrepareDeliveryDayJob.perform_now
      end
    end
  end
end
