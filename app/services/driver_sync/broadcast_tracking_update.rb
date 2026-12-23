module DriverSync
  # Emite en un único mensaje Turbo Stream sobre Action Cable / Solid Cable
  # las actualizaciones en vivo de una ruta, los totales del día y su parada afectada.
  class BroadcastTrackingUpdate
    def self.after_commit(delivery_route:, stop: nil)
      return unless delivery_route

      ActiveRecord.after_all_transactions_commit do
        begin
          new(delivery_route: delivery_route, stop: stop).call
        rescue StandardError => e
          Rails.logger.error("No se pudo actualizar el seguimiento en vivo: #{e.class}: #{e.message}")
        end
      end
    end

    def initialize(delivery_route:, stop: nil)
      @delivery_route_id = delivery_route&.id
      @stop_id = stop&.id
    end

    def call
      return if @delivery_route_id.blank?

      route = DeliveryRoute
        .includes(:company, :driver, :vehicle, :route_reconciliation, stops: [ { customer: :locality }, :closed_by, :water_payments, :water_account_entries, { stop_evidences: { file_attachment: :blob } } ])
        .find_by(id: @delivery_route_id)
      return unless route

      company = route.company
      day_routes = company.delivery_routes
        .for_date(route.scheduled_date)
        .active
        .includes(:stops)
        .to_a

      day_totals = DeliveryRoute.build_day_totals(day_routes)
      driver_totals = if route.driver_id.present?
        DeliveryRoute.build_day_totals(day_routes.select { |r| r.driver_id == route.driver_id })
      end
      stop = @stop_id.present? ? route.stops.find { |s| s.id == @stop_id } : nil

      I18n.with_locale(:es) do
        Time.use_zone(Company::BUENOS_AIRES_TIME_ZONE) do
          Turbo::StreamsChannel.broadcast_render_to(
            company.tracking_stream_key(route.scheduled_date),
            partial: "admin/tracking/live_update",
            locals: {
              route: route,
              stop: stop,
              day_totals: day_totals,
              driver_totals: driver_totals
            }
          )
        end
      end
    end
  end
end
