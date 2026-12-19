class ApplicationJob < ActiveJob::Base
  around_perform do |_job, block|
    I18n.with_locale(:es) do
      Time.use_zone(Company::BUENOS_AIRES_TIME_ZONE, &block)
    end
  end
end
