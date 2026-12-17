module Admin
  class TrackingController < BaseController
    helper_method :format_company_time

    def show
      @date = parse_scheduled_date(params[:date])
      @driver_id = params[:driver_id].presence

      all_routes = current_company.delivery_routes
        .for_date(@date)
        .active
        .includes(
          :driver,
          :vehicle,
          stops: [
            { customer: :locality },
            :closed_by,
            { stop_evidences: { file_attachment: :blob } }
          ]
        )
        .order(:departure_time, :created_at, :id)
        .to_a

      @drivers = current_company.drivers.where(id: all_routes.filter_map(&:driver_id).uniq).order(:name)
      @published_routes_count = all_routes.count { |route| route.status != "draft" }
      @routes = if @driver_id.present?
        all_routes.select { |route| route.driver_id == @driver_id.to_i }
      else
        all_routes
      end

      @day_totals = DeliveryRoute.build_day_totals(@routes)
    end

    private

    def format_company_time(timestamp)
      return nil if timestamp.blank?

      timestamp.in_time_zone(current_company.time_zone).strftime("%H:%M")
    rescue ArgumentError
      timestamp.strftime("%H:%M")
    end
  end
end
