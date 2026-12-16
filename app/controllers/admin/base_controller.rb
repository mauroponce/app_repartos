module Admin
  class BaseController < ApplicationController
    before_action :require_admin!
    layout "admin"

    private

    def parse_scheduled_date(raw)
      Date.parse(raw.to_s)
    rescue ArgumentError
      Date.current
    end
  end
end
