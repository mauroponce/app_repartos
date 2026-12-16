module Driver
  class BaseController < ApplicationController
    before_action :require_driver!
    layout "driver"
  end
end
