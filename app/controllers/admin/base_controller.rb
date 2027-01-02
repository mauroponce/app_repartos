module Admin
  class BaseController < ApplicationController
    before_action :require_admin!
    layout "admin"

    private

    def require_remitos!
      head :not_found unless current_company.uses_remitos?
    end

    def require_water_profile!
      head :not_found unless current_company.customer_account_enabled?
    end

    def parse_scheduled_date(raw)
      Date.parse(raw.to_s)
    rescue ArgumentError
      Time.current.in_time_zone(current_company.time_zone).to_date
    end
  end
end
