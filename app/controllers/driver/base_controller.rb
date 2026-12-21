module Driver
  class BaseController < ApplicationController
    before_action :require_driver!
    before_action :disable_authenticated_cache
    layout "driver"

    private

    def disable_authenticated_cache
      response.headers["Cache-Control"] = "no-store, private"
    end
  end
end
