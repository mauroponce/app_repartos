class ApplicationController < ActionController::Base
  include Authentication

  allow_browser versions: :modern
  around_action :set_company_time_zone

  private

  def set_company_time_zone(&block)
    tz = current_company&.time_zone || Time.zone.name
    Time.use_zone(tz, &block)
  end
end
