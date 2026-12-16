module SuperAdmin
  class BaseController < ApplicationController
    before_action :require_super_admin!
    layout "admin"
  end
end
