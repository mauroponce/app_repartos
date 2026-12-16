module Admin
  class HistoryController < BaseController
    def index
      @routes = current_company.delivery_routes
        .where("scheduled_date < ?", Date.current)
        .active
        .includes(:driver, :vehicle, stops: :customer)
        .order(scheduled_date: :desc, id: :desc)
        .limit(50)
    end
  end
end
