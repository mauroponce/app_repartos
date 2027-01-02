module Driver
  class TodayController < BaseController
    def show
      return head :not_found if params[:company_id].present? && params[:company_id].to_s != current_company.id.to_s

      @today = Time.current.in_time_zone(current_company.time_zone).to_date
      @date = begin
        params[:date].present? ? Date.iso8601(params[:date].to_s) : @today
      rescue ArgumentError
        @today
      end

      if @date == @today && !current_company.delivery_routes.for_date(@date).where(driver_id: current_user.id).visible_to_driver.exists? &&
          (current_company.stops.for_date(@date).unassigned.exists? || current_company.customer_schedules.active.for_weekday(@date.cwday).exists?)
        Planning::PrepareDay.new(company: current_company, scheduled_date: @date).call
      end

      @routes = current_company.delivery_routes
        .for_date(@date)
        .where(driver_id: current_user.id)
        .visible_to_driver
        .includes(:route_reconciliation, stops: [ { customer: :locality }, :stop_evidences, :attempted_deliveries, :water_payments ])
        .order(:departure_time, :id)

      if current_company.water_delivery?
        stops = @routes.flat_map(&:stops)
        ActiveRecord::Associations::Preloader.new(records: stops, associations: :stop_product_lines).call
        @catalog_snapshot = DriverSync::CatalogSnapshot.new(company: current_company, stops: stops, actor: current_user)
        customer_ids = stops.map(&:customer_id).uniq
        @container_balances = current_company.customer_container_balances.where(customer_id: customer_ids)
          .group_by(&:customer_id)
        @account_balances = current_company.water_account_entries.where(customer_id: customer_ids).group(:customer_id).sum(:amount)
        @pending_transfers = current_company.water_payments.where(customer_id: customer_ids,
          method: "transfer", status: "pending").group(:customer_id).sum(:amount)
      end

      respond_to do |format|
        format.html
        format.json { render json: serialize_today_payload }
      end
    end

    private

    def serialize_today_payload
      {
        date: @date.iso8601,
        operational_date: @today.iso8601,
        time_zone: current_company.time_zone,
        company_name: current_company.name,
        snapshot_version: 3,
        business_type: current_company.business_type,
        visit_only: current_company.driver_visit_only?,
        operation_mode: current_company.driver_operation_mode,
        allowed_payment_methods: current_company.allowed_payment_methods,
        water_sizes: current_company.water_sizes,
        water_enabled: current_company.water_enabled?,
        company_id: current_company.id,
        load_control_mode: current_company.water_delivery? && !current_company.driver_visit_only? ? current_company.load_control_mode : "off",
        **(current_company.water_delivery? && !current_company.driver_visit_only? && current_company.load_control_mode != "off" ? {
          load_catalog: current_company.products.current.order(:position, :id).pluck(:id, :name, :sale_unit).map { |id, name, unit| { id: id, name: name, unit: unit } }
        } : {}),
        user_id: current_user.id,
        driver_name: current_user.name,
        fetched_at: Time.current.iso8601,
        incidents: current_company.incidents.where(driver_id: current_user.id, scheduled_date: @date)
          .includes(stop: :customer).prioritized.map { |incident|
            { id: incident.id, subject: incident.subject_label, cause: incident.cause_name,
              status: incident.status, status_label: incident.status_label }
          },
        routes: @routes.map do |route|
          {
            id: route.id,
            name: route.display_name,
            status: route.status,
            departure_time: route.departure_time,
            estimated_finish_time: route.estimated_finish_time,
            cash_to_render: (current_company.driver_visit_only? ? nil : current_company.water_delivery? ?
              route.water_payments.where(method: "cash", source: "driver", status: "confirmed").sum(:amount).to_s("F") :
              route.stops.select { |stop| stop.payment_method == "cash" }.sum { |stop| stop.collected_amount.to_d }.to_d.to_s("F")),
            **(current_company.water_delivery? && !current_company.driver_visit_only? && current_company.load_control_mode != "off" ?
              { load: Water::RouteLoad.new(route).summary, load_reconciled: route.route_reconciliation.present? } : {}),
            stops: route.stops.map do |stop|
              {
                id: stop.id,
                customer_id: stop.customer_id,
                position: stop.position,
                status: stop.status,
                visit_version: stop.updated_at.iso8601(6),
                postponed_at: stop.postponed_at&.iso8601,
                postponement_reason: stop.postponement_reason,
                postponement_time: stop.postponement_time,
                postponement_count: stop.postponement_count,
                customer_name: stop.customer.display_name,
                customer_phone: stop.customer.phone,
                address: stop.visit_address,
                address_details: stop.visit_address_details,
                latitude: stop.visit_latitude&.to_f,
                longitude: stop.visit_longitude&.to_f,
                location_status: stop.visit_location_status,
                location_precision: stop.visit_location_precision,
                google_maps_url: stop.google_maps_url,
                waze_url: stop.waze_url,
                time_window: stop.effective_time_window_label,
                estimated_arrival_time: stop.estimated_arrival_time,
                **(current_company.uses_remitos? ? {
                  remito_number: stop.remito_number,
                  deliveries: stop.attempted_deliveries.map { |delivery| {
                    external_code: delivery.external_code,
                    remito_number: delivery.remito_number,
                    packages_count: delivery.packages_count,
                    notes: delivery.notes
                  } },
                  merchandise_summary: stop.merchandise_summary,
                  packages_count: stop.packages_count,
                  weight_kg: stop.weight_kg&.to_f,
                  amount_to_collect: stop.amount_to_collect&.to_f
                } : {}),
                water_planned_20l: stop.water_planned_20l,
                water_planned_12l: stop.water_planned_12l,
                water_delivered_20l: stop.water_delivered_20l,
                water_delivered_12l: stop.water_delivered_12l,
                water_returned_20l: stop.water_returned_20l,
                water_returned_12l: stop.water_returned_12l,
                **(current_company.water_delivery? ? {
                  dynamic_catalog: @catalog_snapshot.for_stop(stop),
                  container_balances: @container_balances.fetch(stop.customer_id, []).map { |balance|
                    { type_id: balance.returnable_container_type_id, quantity: balance.quantity,
                      opening_known: balance.opening_known?, needs_review: balance.needs_review?,
                      historical_unverified: balance.historical_unverified? }
                  },
                  water_unit_price_20l: stop.water_unit_price_20l&.to_s("F"),
                  water_unit_price_12l: stop.water_unit_price_12l&.to_s("F"),
                  water_pending_20l: stop.water_pending_20l,
                  water_pending_12l: stop.water_pending_12l,
                  water_demand_confirmed: stop.water_demand_confirmed?,
                  water_visit_version: stop.water_visit_version,
                  account_opening_known: stop.customer.water_account_opening_known?,
                  estimated_sale: (stop.catalog_only? ?
                    stop.stop_product_lines.sum(BigDecimal("0")) { |line| line.planned_quantity * line.unit_price.to_d } :
                    stop.water_planned_20l * stop.water_unit_price_20l.to_d +
                      stop.water_planned_12l * stop.water_unit_price_12l.to_d).to_s("F"),
                  actual_sale: stop.water_delivered_value.to_s("F"),
                  account_balance: @account_balances.fetch(stop.customer_id, 0).to_d.to_s("F"),
                  pending_transfers: @pending_transfers.fetch(stop.customer_id, 0).to_d.to_s("F"),
                  projected_balance: (@account_balances.fetch(stop.customer_id, 0).to_d - @pending_transfers.fetch(stop.customer_id, 0).to_d).to_s("F"),
                  payments: stop.water_payments.map { |payment| {
                    method: payment.method, amount: payment.amount.to_s("F"), status: payment.status, source: payment.source
                  } }
                } : {}),
                notes: stop.notes,
                **(current_company.uses_remitos? ? {
                  collected_amount: stop.collected_amount&.to_f,
                  payment_method: stop.payment_method
                } : {}),
                failure_reason: stop.failure_reason,
                rescheduled_to_date: stop.rescheduled_to_date&.iso8601,
                receiver_name: stop.receiver_name,
                driver_notes: stop.driver_notes,
                completed_at: stop.completed_at&.iso8601,
                evidences_count: stop.stop_evidences.size
              }
            end
          }
        end
      }
    end
  end
end
