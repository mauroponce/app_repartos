class ApplicationController < ActionController::Base
  include Authentication

  allow_browser versions: :modern
  around_action :set_locale_and_time_zone

  private

  def set_locale_and_time_zone(&block)
    I18n.with_locale(:es) do
      Time.use_zone(Company::BUENOS_AIRES_TIME_ZONE, &block)
    end
  end
end
