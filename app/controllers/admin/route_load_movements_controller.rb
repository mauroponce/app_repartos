module Admin
  class RouteLoadMovementsController < BaseController
    def create
      route = current_company.delivery_routes.find(params[:id])
      route.with_lock do
        raw_items = params[:items]
        raise Water::RecordRouteLoad::InvalidLoad, "Elegí artículos con cantidades válidas." unless raw_items.is_a?(ActionController::Parameters)
        items = raw_items.values.filter_map do |item|
          raise Water::RecordRouteLoad::InvalidLoad, "Artículo inválido." unless item.is_a?(ActionController::Parameters)
          data = item.permit(:product_id, :returnable_container_type_id, :quantity).to_h
          data if data["quantity"].present? && data["quantity"] != "0"
        end
        Water::RecordRouteLoad.new(route: route, actor: current_user, kind: params[:kind],
          items: items, origin: params[:origin], reason: params[:reason]).call
      end
      redirect_to reconciliation_admin_delivery_route_path(route), notice: "Movimiento de carga registrado."
    rescue Water::RecordRouteLoad::InvalidLoad, ActiveRecord::RecordInvalid => e
      redirect_to reconciliation_admin_delivery_route_path(route), alert: e.message
    end
  end
end
