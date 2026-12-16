module Admin
  class TrackingController < BaseController
    def show
      @date = parse_scheduled_date(params[:date])
      @routes = current_company.delivery_routes
        .for_date(@date)
        .active
        .includes(:driver, :vehicle, stops: :customer)
        .order(:created_at, :id)
    end
  end
end
