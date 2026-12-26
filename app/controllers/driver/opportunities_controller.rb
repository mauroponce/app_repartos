module Driver
  class OpportunitiesController < BaseController
    def index
      unless current_company.water_delivery? &&
          (current_company.driver_orders_enabled? || current_company.driver_spontaneous_sales_enabled? ||
            current_company.driver_independent_collections_enabled? || current_company.driver_customer_creation_enabled? ||
            current_company.commercial_suggestions_enabled?)
        return head :forbidden
      end

      versions = [ current_company.updated_at,
        current_company.customers.maximum(:updated_at), current_company.customer_products.maximum(:updated_at),
        current_company.customer_container_balances.maximum(:updated_at), current_company.water_account_entries.maximum(:updated_at),
        current_company.water_payments.maximum(:updated_at), current_company.stops.maximum(:updated_at),
        current_company.delivery_routes.maximum(:updated_at), current_company.route_load_movements.maximum(:updated_at),
        current_company.commercial_opportunities.maximum(:updated_at),
        current_company.products.maximum(:updated_at), current_company.returnable_container_types.maximum(:updated_at) ]
      return unless stale?(etag: [ current_company.id, current_user.id, Time.current.in_time_zone(current_company.time_zone).to_date, versions ])

      today = Time.current.in_time_zone(current_company.time_zone).to_date
      driver_routes = current_company.delivery_routes.where(driver_id: current_user.id, scheduled_date: today)
        .visible_to_driver.includes(stops: :customer).to_a
      route_stops = driver_routes.flat_map(&:stops)
      route_customer_ids = route_stops.map(&:customer_id).to_set
      pending_elsewhere = current_company.stops.where(scheduled_date: today, status: "pending")
        .where.not(customer_id: route_customer_ids.to_a).pluck(:customer_id).to_set
      points = route_stops.filter_map(&:coordinates)
      candidate_ids = route_customer_ids.to_a
      if points.any?
        latitudes = points.map(&:first)
        longitudes = points.map(&:last)
        candidate_ids = current_company.customers.active.where(id: candidate_ids).or(
          current_company.customers.active.where(latitude: (latitudes.min - 0.05)..(latitudes.max + 0.05),
            longitude: (longitudes.min - 0.05)..(longitudes.max + 0.05))).select(:id)
      end
      commercial = current_company.commercial_suggestions_enabled? ?
        current_company.commercial_opportunities.where(status: "pending").joins(:customer).where(customers: { active: true })
          .where(customer_id: candidate_ids).includes(:customer).order(:id).to_a : []
      active_product_ids = current_company.products.where(active: true).pluck(:id).to_set
      commercial.reject! { |item| item.product_id && !active_product_ids.include?(item.product_id) }
      commercial.reject! { |item| pending_elsewhere.include?(item.customer_id) }
      if current_company.load_control_mode != "off"
        available = driver_routes.to_h do |route|
          [ route.id, Water::RouteLoad.new(route).summary.fetch(:products).to_h { |row| [ row.fetch(:id), row.fetch(:available) ] } ]
        end
        assigned_routes = route_stops.group_by(&:customer_id).transform_values { |stops| stops.map(&:delivery_route_id).uniq }
        commercial.reject! do |item|
          item.product_id && (assigned_routes[item.customer_id] || driver_routes.map(&:id)).none? do |route_id|
            available.fetch(route_id, {}).fetch(item.product_id, 0).positive?
          end
        end
      end
      nearby = points.empty? ? [] : commercial.filter_map do |item|
        next if route_customer_ids.include?(item.customer_id) || !item.customer.located?
        distance = points.map { |point| Routing::DistanceCalculator.haversine_km(point, item.customer.coordinates) }.compact.min
        next unless distance
        next if distance > 3
        [ item.id, (distance * Routing::DistanceCalculator.default_street_factor).round(1) ]
      end.sort_by(&:last).first(12).to_h
      visible_commercial = commercial.select { |item| route_customer_ids.include?(item.customer_id) || nearby.key?(item.id) }
      full_catalog = current_company.driver_orders_enabled? || current_company.driver_spontaneous_sales_enabled? ||
        current_company.driver_independent_collections_enabled? || current_company.driver_customer_creation_enabled?
      customer_scope = current_company.customers.active
      customer_scope = customer_scope.where(id: (route_customer_ids.to_a | visible_commercial.map(&:customer_id))) unless full_catalog
      customers = customer_scope.includes(:locality).order(:name, :id).to_a
      products = full_catalog ? current_company.products.where(active: true).order(:position, :id).to_a : []
      customer_ids = customers.map(&:id)
      special_prices = current_company.customer_products.where(customer_id: customer_ids, product_id: products.map(&:id))
        .where.not(special_price: nil).group_by(&:customer_id)
      account_balances = full_catalog ? current_company.water_account_entries.where(customer_id: customer_ids).group(:customer_id).sum(:amount) : {}
      pending_transfers = full_catalog ? current_company.water_payments.where(customer_id: customer_ids, method: "transfer", status: "pending")
        .group(:customer_id).sum(:amount) : {}
      container_balances = full_catalog ? current_company.customer_container_balances.where(customer_id: customer_ids)
        .group_by(&:customer_id) : {}
      pending_visits = full_catalog ? current_company.stops.where(customer_id: customer_ids, status: "pending",
        scheduled_date: today..(today + 90.days)).includes(:delivery_route).group_by(&:customer_id) : {}

      render json: {
        company_id: current_company.id,
        user_id: current_user.id,
        fetched_at: Time.current.iso8601,
        operational_date: Time.current.in_time_zone(current_company.time_zone).to_date.iso8601,
        permissions: { orders: current_company.driver_orders_enabled?, sales: current_company.driver_spontaneous_sales_enabled?,
          collections: current_company.driver_independent_collections_enabled?,
          customers: current_company.driver_customer_creation_enabled?,
          recurrence: current_company.driver_customer_recurrence_enabled?,
          commercial: current_company.commercial_suggestions_enabled? },
        commercial_suggestions: visible_commercial
          .map { |item| { id: item.id, customer_id: item.customer_id, kind: item.kind,
            explanation: item.explanation, suggested_action: item.suggested_action,
            nearby_distance_km: nearby[item.id], source_signature: item.source_signature } },
        default_locality_id: current_company.depot_locality_id,
        localities: current_company.service_localities.order(:name, :id).map { |locality| {
          id: locality.id, name: locality.label
        } },
        products: products.map { |product| {
          id: product.id, name: product.name, sale_unit: product.sale_unit, price: product.price&.to_s("F"),
          historical_key: product.historical_key, returnable_container_type_id: product.returnable_container_type_id,
          containers_per_unit: product.returnable_container_type_id ? product.containers_per_unit : nil
        } },
        container_types: full_catalog ? current_company.returnable_container_types.order(:id).map { |type| { id: type.id, name: type.name } } : [],
        customers: customers.map { |customer| {
          id: customer.id, name: customer.display_name, phone: customer.phone, address: customer.full_address,
          created_by_driver: customer.created_by_id.present?,
          account_opening_known: full_catalog && customer.water_account_opening_known?,
          account_balance: full_catalog && customer.water_account_opening_known? ? account_balances.fetch(customer.id, 0).to_d.to_s("F") : nil,
          pending_transfers: full_catalog && customer.water_account_opening_known? ? pending_transfers.fetch(customer.id, 0).to_d.to_s("F") : nil,
          special_prices: (special_prices[customer.id] || []).to_h { |entry| [ entry.product_id, entry.special_price.to_s("F") ] },
          container_balances: (container_balances[customer.id] || []).map { |balance| {
            type_id: balance.returnable_container_type_id, known: balance.opening_known?,
            tracked_since_creation: customer.created_by_id.present? && !balance.opening_known?,
            quantity: balance.opening_known? || customer.created_by_id.present? ? balance.quantity : nil
          } },
          pending_visits: (pending_visits[customer.id] || []).map { |stop| {
            id: stop.id, date: stop.scheduled_date.iso8601,
            own_route: stop.delivery_route&.driver_id == current_user.id
          } }
        } }
      }
    end
  end
end
