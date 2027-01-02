module Admin
  class StopsController < BaseController
    before_action :set_stop, only: %i[show edit update update_products destroy assign move skip restore correction preview_correction correct]
    before_action :reject_generic_stop_fields!, only: %i[create update]
    before_action :reject_past_creation!, only: %i[new create]
    before_action :reject_past_mutation!, only: %i[edit update update_products destroy assign move skip restore]

    def new
      @date = parse_scheduled_date(params[:date])
      @preferred_target = params[:assign_target].presence || (params[:delivery_route_id].present? ? "route:#{params[:delivery_route_id]}" : ("driver:#{params[:driver_id]}" if params[:driver_id].present?))
      @stop = current_company.stops.new(
        scheduled_date: @date,
        customer_id: params[:customer_id]
      )
      @creation_key = SecureRandom.uuid
      prepare_new_form
      render layout: false if turbo_frame_request?
    end

    def suggestions
      date = parse_scheduled_date(params[:date])
      if params[:customer_id].present?
        customer = current_company.customers.active.includes(:locality).find_by(id: params[:customer_id])
        return render json: { error: "Elegí un cliente activo." }, status: :not_found unless customer

        if params[:product_id].present?
          product = current_company.products.current.find_by(id: params[:product_id])
          product = nil if product&.historical_key.present? && !current_company.water_catalog_only?
          return render json: { error: "Elegí un producto válido." }, status: :not_found unless product

          price = CustomerProducts::PriceResolver.call(customer: customer, product: product)
          return render json: { price: (view_context.number_to_currency(price, unit: "$", separator: ",", delimiter: ".", precision: 2) if price) }
        end

        defaults = Planning::VisitDefaults.new(company: current_company, customer: customer, date: date, preferred_target: params[:preferred_target])
        existing = current_company.stops.for_date(date).where(customer_id: customer.id).where.not(status: "skipped").order(:id).first
        suggested_target = defaults.suggested_target
        render json: { customer: { id: customer.id, name: customer.display_name, address: customer.full_address,
          usual_20l: customer.water_usual_20l, usual_12l: customer.water_usual_12l },
          target: suggested_target, usual_target: (suggested_target if defaults.usual_target?(suggested_target)), targets: defaults.targets, time_label: defaults.time_label,
          time_mode: defaults.time_mode,
          time_values: defaults.time_values.transform_values { |value| value&.strftime("%H:%M") },
          existing_url: (admin_stop_path(existing) if existing), existing_label: (existing&.closed? ? "Ya hay una visita registrada para esta fecha." : "Ya hay una visita programada para esta fecha.") }
      else
        query = params[:q].to_s.strip
        customers = query.length >= 2 ? current_company.customers.active.search(query).includes(:locality).order(:name, :id).limit(8) : []
        render json: customers.map { |customer| { id: customer.id, name: customer.display_name, address: customer.full_address } }
      end
    end

    def create
      submitted_key = params[:creation_key].to_s
      valid_key = submitted_key.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i)
      if valid_key && (prior_stop = current_company.stops.find_by(creation_key: submitted_key))
        redirect_to planning_return_path || admin_planning_path(date: prior_stop.scheduled_date, route_id: prior_stop.delivery_route_id), notice: "Visita agregada."
        return
      end
      @stop = current_company.stops.new(stop_params)
      @creation_key = valid_key ? submitted_key : SecureRandom.uuid
      @stop.creation_key = @creation_key
      @stop.assignment_locked = true if params.key?(:assign_target) || @stop.delivery_route_id.present?
      customer = scoped_customer(@stop.customer_id)
      route = scoped_delivery_route(@stop.delivery_route_id)
      if route && (!(route.editable? || route.status == "in_progress") || route.scheduled_date != @stop.scheduled_date || (route.driver && (!route.driver.active? || !route.driver.works_on?(@stop.scheduled_date))) ||
          current_company.driver_absences.covering_date(@stop.scheduled_date).where(driver_id: route.driver_id).exists?)
        route = nil
      end
      initial_products = initial_catalog_products(customer)

      if customer && params.dig(:stop, :time_window_mode).blank?
        defaults = Planning::VisitDefaults.new(company: current_company, customer: customer, date: @stop.scheduled_date)
        @stop.time_window_mode = defaults.time_mode
        @stop.preferred_time = defaults.time_values[:preferred_time] if @stop.time_window_mode == "preferred"
        if @stop.time_window_mode == "window"
          @stop.window_start = defaults.time_values[:window_start]
          @stop.window_end = defaults.time_values[:window_end]
        end
      elsif @stop.time_window_mode.blank?
        @stop.time_window_mode = "any"
      end

      if customer && current_company.water_enabled? && !current_company.water_catalog_only?
        catalog_sizes = current_company.catalog_water_sizes
        @stop.water_planned_20l = customer.water_usual_20l if catalog_sizes.include?(20) && params.dig(:stop, :water_planned_20l).nil?
        @stop.water_planned_12l = customer.water_usual_12l if catalog_sizes.include?(12) && params.dig(:stop, :water_planned_12l).nil?
      end

      normalize_time_fields(@stop)
      apply_water_prices(@stop)

      if route.present?
        @stop.position = (route.stops.maximum(:position) || 0) + 1
      end

      saved = false
      replayed = false
      Stop.transaction do
        current_company.lock!("FOR NO KEY UPDATE")
        if (existing_request = current_company.stops.find_by(creation_key: @creation_key))
          @stop = existing_request
          saved = replayed = true
          next
        end
        if customer && current_company.stops.for_date(@stop.scheduled_date).where(customer_id: customer.id).where.not(status: "skipped").exists? && params[:allow_additional_visit] != "1"
          @stop.errors.add(:base, "Ya hay una visita para este cliente en esta fecha. Abrila o confirmá que querés agregar otra.")
          raise ActiveRecord::Rollback
        end
        if params[:assign_target].present? && route.nil? && @stop.valid? && customer
          route = resolve_target_route(@stop.scheduled_date)
          unless route
            @stop.errors.add(:base, "La ruta o el repartidor ya no está disponible para esta jornada.")
            raise ActiveRecord::Rollback
          end
          @stop.position = (route.stops.maximum(:position) || 0) + 1
        end
        @stop.delivery_route = route if route
        saved = save_with_scoped_associations(@stop, customer:, route:)
        raise ActiveRecord::Rollback if !saved && params[:assign_target].present?
        if saved && current_company.water_delivery?
          initial_products.each do |product, quantity, price|
            @stop.stop_product_lines.create!(company: current_company, product: product, product_name: product.name,
              sale_unit: product.sale_unit, planned_quantity: quantity, unit_price: price,
              returnable_container_type: product.returnable_container_type,
              containers_per_unit: product.returnable_container_type_id ? 1 : nil,
              container_snapshot_known: true, operational: false, requested: true)
          end
          StopProductLines::PrepareAdditional.call(@stop)
        end
      end
      if saved
        Planning::RefreshRoutes.call(routes: [ route ], inserted_stops: [ @stop ]) unless replayed
        redirect_to planning_return_path || admin_planning_path(date: @stop.scheduled_date, route_id: @stop.delivery_route_id), notice: "Visita agregada."
      else
        @date = @stop.scheduled_date || Date.current
        prepare_new_form
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    rescue ArgumentError, ActiveRecord::RecordInvalid => e
      @stop.errors.add(:base, e.is_a?(ActiveRecord::RecordInvalid) ? e.record.errors.full_messages.to_sentence : e.message)
      @date = @stop.scheduled_date || Date.current
      prepare_new_form
      render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
    end

    def edit
      @routes = current_company.delivery_routes.for_date(@stop.scheduled_date).active.includes(:driver)
      render layout: false if turbo_frame_request?
    end

    def show
      load_show_context
      render layout: false if turbo_frame_request?
    end

    def update_products
      Water::UpdateVisitProducts.new(company: current_company, stop: @stop, actor: current_user,
        version: params[:water_visit_version], rows: params.fetch(:visit_products, [])).call
      redirect_to admin_planning_path(date: @stop.scheduled_date), status: :see_other, notice: "Cambios guardados."
    rescue Water::UpdateVisitProducts::Invalid, ActiveRecord::RecordInvalid => e
      message = e.is_a?(ActiveRecord::RecordInvalid) ? e.record.errors.full_messages.to_sentence : e.message
      redirect_to admin_stop_path(@stop), status: :see_other, alert: message
    end

    def update
      saved = false
      old_route = new_route = nil
      ActiveRecord::Base.transaction do
        @stop.lock!
        return reject_closed_stop if @stop.closed?
        if @stop.deliveries.exists?
          redirect_to admin_deliveries_path(date: @stop.scheduled_date), alert: "Editá los remitos desde una nueva importación; esta parada reúne entregas identificadas."
          return
        end
        old_route = @stop.delivery_route
        if current_company.water_delivery? && params.dig(:stop, :customer_id).present? && params.dig(:stop, :customer_id).to_s != @stop.customer_id.to_s
          raise ArgumentError, "No se puede cambiar el cliente de una visita con precios congelados."
        end
        original_version = @stop.water_visit_version if current_company.water_delivery?
        if visit_products_submission? && params[:water_visit_version] != original_version
          raise ArgumentError, "La visita cambió; recargá antes de guardar."
        end
        product_changes = prepared_product_changes(@stop, old_route)
        new_product = new_prepared_product(@stop, old_route)
        @stop.assign_attributes(stop_params)
        normalize_time_fields(@stop)
        @stop.assignment_locked = true if @stop.will_save_change_to_delivery_route_id?
        @stop.time_window_locked = true if %i[time_window_mode preferred_time window_start window_end].any? do |field|
          @stop.public_send("will_save_change_to_#{field}?")
        end
        if current_company.water_delivery? && old_route && old_route.status != "draft" &&
            (@stop.will_save_change_to_water_planned_20l? || @stop.will_save_change_to_water_planned_12l?)
          raise ArgumentError, "La visita cambió; recargá antes de modificar los productos." unless params[:water_visit_version] == original_version
          raise ArgumentError, "Confirmá el cambio: el repartidor puede tener una versión anterior descargada." unless params[:confirm_product_change] == "1"
        end
        apply_water_prices(@stop)
        customer = scoped_customer(@stop.customer_id)
        new_route = scoped_delivery_route(@stop.delivery_route_id)

        if new_route.present? && new_route != old_route
          new_route.lock!
          unless new_route.scheduled_date == @stop.scheduled_date &&
              (new_route.editable? || new_route.status == "in_progress") &&
              (new_route.driver.nil? || new_route.driver.active?) &&
              !current_company.driver_absences.covering_date(@stop.scheduled_date).where(driver_id: new_route.driver_id).exists?
            raise ArgumentError, "La ruta de destino ya no admite esta visita."
          end
          @stop.position = (new_route.stops.maximum(:position) || 0) + 1
          @stop.status = "pending" if @stop.status == "skipped"
        end

        if (saved = save_with_scoped_associations(@stop, customer:, route: new_route))
          if visit_products_submission?
            Water::UpdateVisitProducts.new(company: current_company, stop: @stop, actor: current_user,
              version: @stop.water_visit_version, rows: params.fetch(:visit_products, [])).call
          end
          product_changes.each { |line, quantity| line.update!(planned_quantity: quantity) }
          if new_product
            product, quantity, price = new_product
            @stop.stop_product_lines.create!(company: current_company, product: product, product_name: product.name,
              sale_unit: product.sale_unit, planned_quantity: quantity, unit_price: price,
              returnable_container_type_id: product.returnable_container_type_id,
              containers_per_unit: product.returnable_container_type_id ? 1 : nil,
              container_snapshot_known: true, operational: false, requested: true)
          end
          @stop.touch if product_changes.any? || new_product
          redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: @stop.delivery_route_id),
            notice: detail_form_submission? ? "Cambios guardados." : "Parada actualizada."
        else
          if detail_form_submission?
            load_show_context
            render :show, status: :unprocessable_entity, layout: !turbo_frame_request?
          else
            @routes = current_company.delivery_routes.for_date(@stop.scheduled_date).active.includes(:driver)
            render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
          end
        end
      end
      if saved
        Planning::RefreshRoutes.call(routes: [ old_route, new_route ], inserted_stops: new_route != old_route ? [ @stop ] : [])
        [ old_route, new_route ].compact.uniq(&:id).each do |affected|
          DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: affected)
        end
      end
    rescue ArgumentError, Water::UpdateVisitProducts::Invalid, ActiveRecord::RecordInvalid => e
      if detail_form_submission?
        @stop.reload
        @stop.errors.add(:base, e.message)
        load_show_context
        render :show, status: :unprocessable_entity, layout: !turbo_frame_request?
      else
        @stop.errors.add(:base, e.message)
        @routes = current_company.delivery_routes.for_date(@stop.scheduled_date).active.includes(:driver)
        render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def assign
      return reject_closed_stop if @stop.closed?
      old_route = @stop.delivery_route
      new_route = nil
      driver_target = params[:assign_target].to_s.start_with?("driver:")
      prepared_route = current_company.with_lock("FOR NO KEY UPDATE") { resolve_target_route(@stop.scheduled_date) } if driver_target
      ActiveRecord::Base.transaction do
        @stop.lock!
        old_route = @stop.delivery_route
        if @stop.closed? || @stop.status != "pending" && @stop.status != "skipped"
          @stop.errors.add(:base, "La visita cambió de estado; actualizá la planificación.")
          raise ActiveRecord::RecordInvalid.new(@stop)
        end
        new_route = driver_target ? prepared_route : resolve_target_route(@stop.scheduled_date)
        new_route&.lock!
        if new_route && (!(new_route.editable? || new_route.status == "in_progress") ||
            new_route.scheduled_date != @stop.scheduled_date || (new_route.driver && !new_route.driver.active?) ||
            current_company.driver_absences.covering_date(@stop.scheduled_date).where(driver_id: new_route.driver_id).exists?)
          @stop.errors.add(:base, "La ruta de destino ya no admite cambios.")
          raise ActiveRecord::RecordInvalid.new(@stop)
        end
        new_pos = new_route ? (new_route.stops.maximum(:position) || 0) + 1 : 0
        @stop.update!(delivery_route: new_route, position: new_pos, status: "pending", assignment_locked: true) unless new_route.nil? &&
          (params[:assign_target].to_s.start_with?("route:", "driver:") || params[:delivery_route_id].present?)
      end
      if new_route.nil? && (params[:assign_target].to_s.start_with?("route:", "driver:") || params[:delivery_route_id].present?)
        redirect_to planning_return_path || admin_planning_path(date: @stop.scheduled_date, route_id: old_route&.id),
          status: :see_other,
          alert: "La ruta de destino no está disponible para esta fecha."
        return
      end

      Planning::RefreshRoutes.call(routes: [ old_route, new_route ], inserted_stops: [ @stop ])
      [ old_route, new_route ].compact.uniq(&:id).each do |affected|
        DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: affected)
      end

      tab = params[:tab].presence
      target_route_id = tab == "all" ? nil : (new_route&.id || old_route&.id)
      destination = planning_return_path || (params[:from_tracking] == "1" ? admin_tracking_path(date: @stop.scheduled_date) :
        admin_planning_path(date: @stop.scheduled_date, tab: tab, route_id: target_route_id)
      )
      redirect_to destination,
        status: :see_other,
        notice: new_route ? "Visita asignada a #{new_route.display_name}." : "Visita sin asignar."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to planning_return_path || admin_planning_path(date: @stop.scheduled_date), status: :see_other, alert: e.record.errors.full_messages.to_sentence
    end

    def bulk_assign
      date = parse_scheduled_date(params[:date])
      if date < operational_today
        redirect_to admin_planning_path(date: date), status: :see_other, alert: "Las visitas históricas sólo admiten resolución auditada."
        return
      end
      stop_ids = Array(params[:stop_ids]).map(&:to_i).uniq
      stops = current_company.stops.for_date(date).where(id: stop_ids).includes(:delivery_route, :customer).to_a
      missing_ids = stop_ids - stops.map(&:id)
      if missing_ids.any?
        redirect_to planning_return_path || admin_planning_path(date: date, tab: "all"),
          status: :see_other,
          alert: "No se asignó ninguna visita. Las visitas #{missing_ids.join(', ')} ya no están disponibles para esta jornada."
        return
      end

      if stops.empty?
        redirect_to planning_return_path || admin_planning_path(date: date, tab: "all"),
          status: :see_other,
          alert: "Seleccioná al menos una parada y un repartidor de destino."
        return
      end
      target_route = nil
      affected_routes = []
      driver_target = params[:assign_target].to_s.start_with?("driver:")
      prepared_route = current_company.with_lock("FOR NO KEY UPDATE") { resolve_target_route(date) } if driver_target
      ActiveRecord::Base.transaction do
        stops.sort_by(&:id).each(&:lock!)
        invalid_stops = stops.select { |stop| stop.closed? || stop.status != "pending" && stop.status != "skipped" }
        if invalid_stops.any?
          invalid_stops.first.errors.add(:base, "No se asignó ninguna visita. Cambiaron de estado: #{invalid_stops.map { |stop| "#{stop.customer.display_name} (#{stop.id})" }.join(', ')}.")
          raise ActiveRecord::RecordInvalid.new(invalid_stops.first)
        end
        target_route = driver_target ? prepared_route : resolve_target_route(date)
        unless target_route
          stops.first.errors.add(:base, "Seleccioná una ruta o repartidor de destino disponible.")
          raise ActiveRecord::RecordInvalid.new(stops.first)
        end
        target_route.lock!
        unless (target_route.editable? || target_route.status == "in_progress") && target_route.scheduled_date == date &&
            (target_route.driver.nil? || target_route.driver.active?) &&
            !current_company.driver_absences.covering_date(date).where(driver_id: target_route.driver_id).exists?
          target_route.errors.add(:base, "La ruta de destino ya no admite cambios.")
          raise ActiveRecord::RecordInvalid.new(target_route)
        end
        affected_routes << target_route
        next_pos = (target_route.stops.maximum(:position) || 0) + 1
        stops.each do |stop|
          affected_routes << stop.delivery_route if stop.delivery_route.present?
          stop.update!(delivery_route: target_route, position: next_pos, status: "pending", assignment_locked: true)
          next_pos += 1
        end
      end
      Planning::RefreshRoutes.call(routes: affected_routes, inserted_stops: stops)
      affected_routes.compact.uniq(&:id).each do |affected|
        DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: affected)
      end

      redirect_to planning_return_path || admin_planning_path(date: date, tab: "all"),
        status: :see_other,
        notice: "Se asignaron #{stops.size} parada(s) a #{target_route.display_name}."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to planning_return_path || admin_planning_path(date: date, tab: "all"), status: :see_other, alert: e.record.errors.full_messages.to_sentence
    end

    def move
      route = nil
      ActiveRecord::Base.transaction do
        @stop.lock!
        return reject_closed_stop if @stop.closed?
        route = @stop.delivery_route
        if route
          ordered = route.stops.where.not(status: "skipped").ordered.to_a
          ordered.sort_by(&:id).each(&:lock!)
          route.lock!
          unless route.editable? && @stop.reload.status == "pending"
            redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: route.id), status: :see_other, alert: "La visita o la ruta ya no admite cambios de orden."
            return
          end
          ordered = route.stops.where.not(status: "skipped").ordered.to_a
          idx = ordered.index { |stop| stop.id == @stop.id }
          target = params[:direction] == "up" ? idx - 1 : idx + 1 if idx
          if target&.between?(0, ordered.size - 1) && ordered[target].reload.status == "pending"
            ordered[idx], ordered[target] = ordered[target], ordered[idx]
            ordered.each_with_index { |stop, i| stop.update_column(:position, i + 1) }
          end
        end
      end
      Planning::RefreshRoutes.call(routes: [ route ])
      DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: route)
      redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: route&.id), status: :see_other
    end

    def skip
      old_route = nil
      ActiveRecord::Base.transaction do
        @stop.lock!
        return reject_closed_stop if @stop.closed?
        old_route = @stop.delivery_route
        old_route&.lock!
        unless @stop.status == "pending" && (old_route.nil? || old_route.editable?)
          redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: old_route&.id), status: :see_other, alert: "La visita o la ruta ya no permite omitirla."
          return
        end
        @stop.update!(delivery_route: nil, position: 0, status: "skipped")
      end
      Planning::RefreshRoutes.call(routes: [ old_route ])
      DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: old_route)
      redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: old_route&.id),
        status: :see_other,
        notice: "Visita omitida para esta fecha."
    end

    def restore
      ActiveRecord::Base.transaction do
        @stop.lock!
        return reject_closed_stop if @stop.closed?
        unless @stop.status == "skipped"
          redirect_to admin_planning_path(date: @stop.scheduled_date), status: :see_other, alert: "La visita ya no está omitida."
          return
        end
        @stop.update!(status: "pending", assignment_locked: false)
      end
      Routing::ClusterPlanner.new(company: current_company, scheduled_date: @stop.scheduled_date,
        stops: [ @stop ], assign_floating: false).call
      Planning::RefreshRoutes.call(routes: [ @stop.reload.delivery_route ])
      redirect_to admin_planning_path(date: @stop.scheduled_date), status: :see_other, notice: "Visita recuperada a pendientes."
    end

    def destroy
      date = @stop.scheduled_date
      route = nil
      notice_msg = nil
      ActiveRecord::Base.transaction do
        @stop.lock!
        return reject_closed_stop if @stop.closed?
        if @stop.deliveries.exists?
          redirect_to admin_deliveries_path(date: @stop.scheduled_date), alert: "Esta parada contiene entregas importadas. Omitila si no se reparte hoy."
          return
        end
        route = @stop.delivery_route
        route&.lock!
        if @stop.customer_schedule_id.present?
          @stop.update!(status: "skipped", delivery_route: nil, position: 0)
          notice_msg = "Visita omitida para esta fecha."
        else
          @stop.destroy!
          notice_msg = "Parada eliminada."
        end
      end
      Planning::RefreshRoutes.call(routes: [ route ])
      redirect_to admin_planning_path(date: date, route_id: route&.id), notice: notice_msg
    end

    def correction
      if @stop.status == "visited"
        render :visit_correction
        return
      end
      if current_company.water_delivery?
        if Water::CorrectClosure.dynamic?(@stop)
          load_dynamic_correction_review
          render :water_dynamic_correction_review
        elsif later_attempt?(@stop)
          redirect_to admin_tracking_path(date: @stop.scheduled_date), alert: "La visita tiene un reintento vinculado; concilialo antes de corregir."
        elsif !@stop.closed?
          redirect_to admin_tracking_path(date: @stop.scheduled_date), alert: "La visita todavía no tiene un cierre."
        else
          render :water_correction
        end
        return
      end
      if later_attempt?(@stop)
        redirect_to admin_tracking_path(date: @stop.scheduled_date), alert: "Esta visita tiene un reintento vinculado. Conciliá el reintento antes de corregir el cierre anterior."
      elsif @stop.status == "rescheduled"
        redirect_to admin_tracking_path(date: @stop.scheduled_date), alert: "Revisá primero la visita futura vinculada a esta reprogramación."
      elsif !@stop.closed?
        redirect_to admin_tracking_path(date: @stop.scheduled_date), alert: "La parada todavía no tiene un cierre."
      end
    end

    def preview_correction
      return head :not_found unless current_company.water_delivery? && Water::CorrectClosure.dynamic?(@stop)

      @submission = dynamic_correction_input
      @preview = dynamic_correction_service(@submission).preview
      load_dynamic_correction_review
      if @review.nil? || @submission[:expected_version] != @stop.water_visit_version ||
          (@review[:retry_version] && @submission[:expected_retry_version] != @review[:retry_version])
        @preview = nil
        @submission = nil
        flash.now[:alert] = "La visita cambió; revisá los datos actualizados antes de continuar."
      end
      render :water_dynamic_correction_review
    rescue Water::CorrectDynamicClosure::InvalidCorrection => e
      render_dynamic_correction_error(e)
    end

    def correct
      if @stop.status == "visited"
        correct_visited
        return
      end
      if current_company.water_delivery?
        if Water::CorrectClosure.dynamic?(@stop)
          dynamic_correction_service(dynamic_correction_input).call
          DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: @stop.delivery_route, stop: @stop)
          redirect_to correction_admin_stop_path(@stop), notice: "Corrección registrada. Los cobros no se modificaron."
          return
        end
        Water::CorrectProfileClosure.new(stop: @stop, actor: current_user, reason: params[:reason],
          status: params[:status], delivered_20l: params[:water_delivered_20l],
          delivered_12l: params[:water_delivered_12l], returned_20l: params[:water_returned_20l],
          returned_12l: params[:water_returned_12l]).call
        DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: @stop.delivery_route, stop: @stop)
        redirect_to admin_tracking_path(date: @stop.scheduled_date), notice: "Corrección registrada con movimientos de envases y cuenta."
        return
      end
      if later_attempt?(@stop)
        redirect_to admin_tracking_path(date: @stop.scheduled_date), alert: "Esta visita tiene un reintento vinculado. Conciliá el reintento antes de corregir el cierre anterior."
        return
      end
      unless @stop.closed?
        redirect_to admin_tracking_path(date: @stop.scheduled_date), alert: "La parada todavía no tiene un cierre."
        return
      end
      reason = params[:reason].to_s.strip
      status = params[:status].to_s
      amount = params[:collected_amount].presence
      exception_reason = params[:collection_exception_reason].to_s.strip.presence
      if status != "pending" && amount.present? && amount.to_d.positive? &&
          (@stop.amount_to_collect.nil? || amount.to_d > @stop.amount_to_collect.to_d) &&
          (params[:collection_exception_confirmed] != "1" || exception_reason.blank?)
        redirect_to correction_admin_stop_path(@stop), alert: "Confirmá el cobro superior o no previsto e indicá un motivo."
        return
      end
      if @stop.status == "rescheduled" || status == "rescheduled"
        redirect_to admin_tracking_path(date: @stop.scheduled_date), alert: "Las reprogramaciones tienen una visita futura vinculada. Revisá esa visita antes de corregir."
        return
      end
      unless reason.length >= 10 && %w[pending delivered partially_delivered not_delivered].include?(status)
        redirect_to correction_admin_stop_path(@stop), alert: "Indicá un motivo de al menos 10 caracteres y un estado válido."
        return
      end

      route = @stop.delivery_route
      ActiveRecord::Base.transaction do
        @stop.lock!
        if later_attempt?(@stop)
          @stop.errors.add(:base, "La visita tiene un reintento vinculado.")
          raise ActiveRecord::RecordInvalid.new(@stop)
        end
        old = @stop.attributes.slice("status", "failure_reason", "rescheduled_to_date", "collected_amount", "payment_method", "receiver_name", "driver_notes", "recorded_latitude", "recorded_longitude", "completed_at", "closed_by_id", "water_delivered_20l", "water_delivered_12l", "water_returned_20l", "water_returned_12l")
        Water::CorrectClosure.new(stop: @stop, actor: current_user, reason: reason, status: status,
          delivered_20l: params[:water_delivered_20l], delivered_12l: params[:water_delivered_12l],
          returned_20l: params[:water_returned_20l], returned_12l: params[:water_returned_12l]).call
        @stop.update!(status: status,
          failure_reason: status == "delivered" || status == "pending" ? nil : params[:failure_reason].presence,
          rescheduled_to_date: nil,
          collected_amount: status == "pending" ? nil : params[:collected_amount].presence,
          collection_exception_reason: status == "pending" ? nil : exception_reason,
          payment_method: status == "pending" ? nil : params[:payment_method].presence,
          receiver_name: status == "pending" ? nil : @stop.receiver_name,
          driver_notes: status == "pending" ? nil : params[:driver_notes].presence,
          recorded_latitude: status == "pending" ? nil : @stop.recorded_latitude,
          recorded_longitude: status == "pending" ? nil : @stop.recorded_longitude,
          completed_at: status == "pending" ? nil : @stop.completed_at || Time.current,
          closed_by_id: status == "pending" ? nil : @stop.closed_by_id)
        if status == "pending" && route.status == "completed"
          route.update!(status: "in_progress", completed_at: nil)
        end
        route.record_event!(kind: "stop_corrected", actor: current_user,
          description: "Parada ##{@stop.id} corregida: #{reason}",
          metadata: { stop_id: @stop.id, reason: reason, before: old, after: @stop.attributes.slice(*old.keys),
            support_access_id: Current.support_access&.id })
      end
      DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: route, stop: @stop)
      redirect_to admin_tracking_path(date: @stop.scheduled_date), notice: "Corrección registrada en el historial de la ruta."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to correction_admin_stop_path(@stop), alert: e.record.errors.full_messages.to_sentence
    rescue Water::CorrectClosure::InvalidCorrection => e
      redirect_to correction_admin_stop_path(@stop), alert: e.message
    rescue Water::CorrectProfileClosure::InvalidCorrection => e
      redirect_to correction_admin_stop_path(@stop), alert: e.message
    rescue Water::CorrectDynamicClosure::InvalidCorrection => e
      render_dynamic_correction_error(e)
    end

    private

    def detail_form_submission?
      params[:detail_form] == "1"
    end

    def visit_products_submission?
      detail_form_submission? && current_company.water_delivery? && params[:visit_products_present] == "1"
    end

    def load_show_context
      @route = @stop.delivery_route
      routes = current_company.delivery_routes.for_date(@stop.scheduled_date).active.includes(:driver).order(:id).to_a
      @routes = (routes + [ @route ]).compact.uniq(&:id)
      absent_ids = current_company.driver_absences.covering_date(@stop.scheduled_date).pluck(:driver_id)
      @assign_target_options = routes.select { |route| (route.editable? || route.status == "in_progress") && (route.driver.nil? || route.driver.active?) && !absent_ids.include?(route.driver_id) }.map { |route| [ route.driver&.name || route.display_name, "route:#{route.id}" ] }
      assigned_driver_ids = routes.filter_map(&:driver_id).to_set
      @assign_target_options += current_company.active_drivers.order(:name).reject { |driver| assigned_driver_ids.include?(driver.id) || absent_ids.include?(driver.id) }
        .map { |driver| [ driver.name, "driver:#{driver.id}" ] }
      if @stop.pending_revisit?
        @revisit_routes = routes.select { |route| route.driver&.active? && route.status.in?(%w[published in_progress]) && !absent_ids.include?(route.driver_id) }
        @revisit_history = current_company.sync_operations.where(action: "postpone_stop", status: "applied", stop_id: @stop.id)
          .includes(:user).order(:processed_at, :id).group_by(&:stop_id)
      end
    end

    def correct_visited
      reason = params[:reason].to_s.strip
      unless params[:status] == "pending" && reason.length.between?(10, 300)
        redirect_to correction_admin_stop_path(@stop), alert: "Indicá un motivo de entre 10 y 300 caracteres."
        return
      end
      route = @stop.delivery_route
      ActiveRecord::Base.transaction do
        @stop.lock!
        route&.lock!
        if @stop.status != "visited" || @stop.updated_at.iso8601(6) != params[:visit_version].to_s ||
            route.nil? || route.status == "cancelled" || route.route_reconciliation.present? || later_attempt?(@stop) ||
            @stop.water_payments.exists? || @stop.water_account_entries.exists? || @stop.water_container_movements.exists? ||
            @stop.stop_product_lines.where("delivered_quantity > 0").exists? ||
            [ @stop.water_delivered_20l, @stop.water_delivered_12l, @stop.water_returned_20l, @stop.water_returned_12l ].any?(&:positive?)
          @stop.errors.add(:base, "La visita cambió o tiene registros vinculados. Revisá su historial antes de corregirla.")
          raise ActiveRecord::RecordInvalid.new(@stop)
        end
        @stop.update!(status: "pending", completed_at: nil, closed_by: nil)
        route.update!(status: "in_progress", completed_at: nil) if route.status == "completed"
        route.record_event!(kind: "stop_corrected", actor: current_user,
          description: "Visita ##{@stop.id} reabierta: #{reason}",
          metadata: { stop_id: @stop.id, reason: reason, before: "visited", after: "pending",
            support_access_id: Current.support_access&.id })
      end
      DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: route, stop: @stop)
      redirect_to admin_planning_path(date: @stop.scheduled_date), notice: "Visita reabierta y corrección registrada."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to correction_admin_stop_path(@stop), alert: e.record.errors.full_messages.to_sentence
    end

    def normalize_time_fields(stop)
      stop.preferred_time = nil unless stop.time_window_mode == "preferred"
      unless stop.time_window_mode == "window"
        stop.window_start = nil
        stop.window_end = nil
      end
    end

    def prepare_new_form
      @selected_customer = current_company.customers.active.includes(:locality).find_by(id: @stop.customer_id)
      @preferred_target ||= params[:assign_target].presence
      @visit_defaults = Planning::VisitDefaults.new(company: current_company, customer: @selected_customer,
        date: @date, preferred_target: @preferred_target)
      @assign_target = if @stop.errors.any? && params.key?(:assign_target)
        params[:assign_target]
      else
        @visit_defaults.suggested_target
      end
      @duplicate_stop = current_company.stops.for_date(@date).where(customer_id: @selected_customer.id).where.not(status: "skipped").order(:id).first if @selected_customer
      @creation_key ||= SecureRandom.uuid
    end

    def render_dynamic_correction_error(error)
      @submission = dynamic_correction_input
      load_dynamic_correction_review
      if @submission[:expected_version] != @stop.water_visit_version ||
          (@review && @review[:retry_version] && @submission[:expected_retry_version] != @review[:retry_version])
        @submission = nil
        @correction_id = SecureRandom.uuid
      end
      flash.now[:alert] = error.message
      render :water_dynamic_correction_review, status: :unprocessable_entity
    end

    def dynamic_correction_input
      { correction_id: params[:correction_id], expected_version: params[:expected_version],
        expected_retry_version: params[:expected_retry_version], reason: params[:reason], status: params[:status],
        quantities: correction_quantity_map(:quantities), pending_quantities: correction_quantity_map(:pending_quantities),
        returns: correction_quantity_map(:returns) }
    end

    def correction_quantity_map(name)
      map = params[name]
      return {} unless map.is_a?(ActionController::Parameters)

      map.each_pair.to_h { |key, value| [ key, value.is_a?(String) ? value : nil ] }
    end

    def dynamic_correction_service(input)
      Water::CorrectDynamicClosure.new(stop: @stop, actor: current_user, **input)
    end

    def load_dynamic_correction_review
      @stop.reload
      @product_lines = @stop.stop_product_lines.where(operational: true).includes(:returnable_container_type).order(:id)
      @original_sale = @stop.water_account_entries.find_by(kind: "sale")
      operations = @stop.sync_operations.where(action: %w[close_stop create_sale], status: "applied").to_a
      @original_payload = operations.first.payload if operations.one?
      @corrections = @stop.water_closure_corrections.includes(:actor).order(:id)
      @evidences = @stop.stop_evidences.includes(file_attachment: :blob)
      @container_types = current_company.returnable_container_types.index_by { |type| type.id.to_s }
      @review = Water::CorrectDynamicClosure.new(stop: @stop, actor: current_user).review
      @retry_stop = current_company.stops.find_by(id: @review[:retry_stop_id]) if @review[:retry_stop_id]
      @correction_id = @submission&.fetch(:correction_id) || SecureRandom.uuid
      @correction_id = SecureRandom.uuid unless Water::CorrectDynamicClosure::UUID.match?(@correction_id.to_s)
    rescue Water::CorrectDynamicClosure::InvalidCorrection => e
      @review_error = e.message
    end

    def new_prepared_product(stop, route)
      id = params[:new_product_id].to_s
      return if id.blank?
      unless current_company.water_delivery? && stop.dynamic_delivery_required? && id.match?(/\A[1-9]\d{0,18}\z/) && id.to_i <= 9_223_372_036_854_775_807
        raise ArgumentError, "Seleccioná un producto válido para esta visita."
      end
      quantity = params[:new_product_quantity].to_s
      unless quantity.match?(/\A\d{1,10}\z/) && quantity.to_i.between?(1, 2_147_483_647)
        raise ArgumentError, "Indicá una cantidad mayor que cero para el producto."
      end
      stop.customer.lock!
      raise ArgumentError, "La visita cambió; recargá antes de modificar los productos." unless params[:water_visit_version] == stop.water_visit_version
      if route && route.status != "draft" && params[:confirm_product_change] != "1"
        raise ArgumentError, "Confirmá el cambio: el repartidor puede tener una versión anterior descargada."
      end
      available = current_company.products.current
      available = available.where(historical_key: nil) unless stop.catalog_only?
      product = available.lock.find_by(id: id)
      raise ArgumentError, "Seleccioná un producto de esta empresa." unless product
      raise ArgumentError, "El producto ya está incluido en la visita." if stop.stop_product_lines.exists?(product_id: product.id)
      stop.customer.association(:customer_products).reset
      price = CustomerProducts::PriceResolver.call(customer: stop.customer, product: product)
      raise ArgumentError, "El producto no tiene precio configurado." if price.nil?
      [ product, quantity.to_i, price ]
    end

    def initial_catalog_products(customer)
      raw = params[:new_products]
      return [] if raw.blank?
      unless raw.is_a?(Array) && raw.size <= 10 && raw.all? { |entry| entry.is_a?(ActionController::Parameters) || entry.is_a?(Hash) }
        raise ArgumentError, "Elegí hasta diez productos válidos por visita."
      end
      entries = raw.select { |entry| entry[:product_id].present? }
      return [] if entries.empty?
      raise ArgumentError, "Seleccioná un cliente válido." unless current_company.water_delivery? && current_company.dynamic_delivery_enabled? && customer

      ids = entries.map { |entry| entry[:product_id].to_s }
      raise ArgumentError, "No repitas productos en el pedido." if ids.uniq.size != ids.size
      entries.map do |entry|
        id = entry[:product_id].to_s
        quantity = entry[:quantity].to_s
        raise ArgumentError, "Seleccioná un producto válido para esta visita." unless id.match?(/\A[1-9]\d{0,18}\z/)
        unless quantity.match?(/\A\d{1,10}\z/) && quantity.to_i.between?(1, 2_147_483_647)
          raise ArgumentError, "Indicá una cantidad mayor que cero para el producto."
        end
        available = current_company.products.current
        available = available.where(historical_key: nil) unless current_company.water_catalog_only?
        product = available.find_by(id: id)
        raise ArgumentError, "Seleccioná un producto de esta empresa." unless product
        price = CustomerProducts::PriceResolver.call(customer: customer, product: product)
        raise ArgumentError, "El producto no tiene precio configurado." if price.nil?

        [ product, quantity.to_i, price ]
      end
    end

    def prepared_product_changes(stop, route)
      raw = params[:product_quantities]
      return [] if raw.nil?
      unless current_company.water_delivery? && stop.dynamic_delivery_required? && raw.is_a?(ActionController::Parameters)
        raise ArgumentError, "Los productos no corresponden a una visita dinámica."
      end

      lines = stop.stop_product_lines.includes(:product).select { |line| !line.operational? && (stop.catalog_only? || line.product.historical_key.blank?) }.index_by { |line| line.id.to_s }
      changes = []
      raw.each_pair do |id, value|
        line = lines[id]
        raise ArgumentError, "Hay productos que no pertenecen a esta visita." unless line
        text = value.to_s
        raise ArgumentError, "Indicá cantidades enteras no negativas." unless text.match?(/\A\d{1,10}\z/) && text.to_i <= 2_147_483_647
        changes << [ line, text.to_i ] if line.planned_quantity != text.to_i
      end
      return changes if changes.empty?

      raise ArgumentError, "La visita cambió; recargá antes de modificar los productos." unless params[:water_visit_version] == stop.water_visit_version
      if route && route.status != "draft" && params[:confirm_product_change] != "1"
        raise ArgumentError, "Confirmá el cambio: el repartidor puede tener una versión anterior descargada."
      end
      changes
    end

    def reject_generic_stop_fields!
      return unless current_company.water_delivery?

      forbidden = %w[remito_number merchandise_summary packages_count weight_kg amount_to_collect]
      head :unprocessable_entity if forbidden.any? { |field| params.dig(:stop, field).present? }
    end

    def later_attempt?(stop)
      moved_delivery = stop.delivery_attempts.includes(delivery: :stop).any? do |attempt|
        current = attempt.delivery.stop
        current.id != stop.id
      end
      moved_delivery || stop.incidents.includes(:rescheduled_stop).any? do |incident|
        incident.rescheduled_stop_id.present?
      end
    end

    def set_stop
      @stop = current_company.stops.find(params[:id])
    end

    def operational_today
      Time.current.in_time_zone(current_company.time_zone).to_date
    end

    def reject_past_creation!
      date = parse_scheduled_date(params.dig(:stop, :scheduled_date) || params[:date])
      return unless date < operational_today

      redirect_to admin_planning_path(date: date), status: :see_other,
        alert: "No se pueden agregar visitas a una jornada pasada. Resolvé las visitas pendientes desde su detalle."
    end

    def reject_past_mutation!
      return unless @stop.scheduled_date < operational_today

      redirect_to admin_planning_path(date: @stop.scheduled_date), status: :see_other,
        alert: "La jornada es histórica. La visita sólo admite resolución auditada."
    end

    def scoped_customer(customer_id)
      return nil if customer_id.blank?

      current_company.customers.find_by(id: customer_id)
    end

    def scoped_delivery_route(route_id)
      return nil if route_id.blank?

      current_company.delivery_routes.find_by(id: route_id)
    end

    def resolve_target_route(date)
      target = params[:assign_target].to_s
      if target.start_with?("route:")
        route = current_company.delivery_routes.find_by(id: target.delete_prefix("route:"))
        allowed = route&.editable? || route&.status == "in_progress"
        return route if allowed && route.scheduled_date == date && (route.driver.nil? || route.driver.active? && route.driver.works_on?(date)) && !current_company.driver_absences.covering_date(date).where(driver_id: route.driver_id).exists?
        return nil
      elsif target.start_with?("driver:")
        driver = current_company.drivers.find_by(id: target.delete_prefix("driver:"))
        return nil unless driver&.active? && driver.works_on?(date) && !current_company.driver_absences.covering_date(date).where(driver_id: driver.id).exists?
        routes = current_company.delivery_routes.for_date(date).where(driver_id: driver.id)
        routes = routes.active
        existing = routes.order(:id).first
        return existing if existing && (existing.editable? || existing.status == "in_progress")
        return nil if existing

        departure = driver.shift_for(date)&.dig("start").presence || current_company.default_departure_time
        return current_company.delivery_routes.create!(
          scheduled_date: date,
          driver: driver,
          status: "draft",
          departure_time: departure,
          origin_type: current_company.depot_coordinates ? "depot" : "first_stop",
          return_to_depot: current_company.depot_coordinates.present? && current_company.return_to_depot?
        )
      elsif params[:delivery_route_id].present?
        route = current_company.delivery_routes.find_by(id: params[:delivery_route_id])
        return route if route && (route.editable? || route.status == "in_progress") && route.scheduled_date == date && (route.driver.nil? || route.driver.active? && route.driver.works_on?(date)) && !current_company.driver_absences.covering_date(date).where(driver_id: route.driver_id).exists?
      end

      nil
    end

    def planning_return_path
      path = params[:return_to].to_s
      base = admin_planning_path
      path if path == base || path.start_with?("#{base}?")
    end

    def save_with_scoped_associations(stop, customer:, route:)
      stop.valid?
      if stop.customer_id.present? && customer.nil? && stop.errors[:customer].blank?
        stop.errors.add(:customer, "debe pertenecer a la misma empresa")
      end
      if stop.delivery_route_id.present? && route.nil? && stop.errors[:delivery_route].blank?
        stop.errors.add(:delivery_route, "debe pertenecer a la misma empresa")
      end

      return false if stop.errors.any?

      stop.save!(validate: false)
      true
    end

    def reject_closed_stop
      redirect_to admin_planning_path(date: @stop.scheduled_date, route_id: @stop.delivery_route_id),
        status: :see_other,
        alert: "La entrega ya está cerrada. Usá una corrección administrativa con motivo."
    end

    def stop_params
      fields = %i[scheduled_date delivery_route_id customer_id notes time_window_mode preferred_time window_start window_end]
      if current_company.water_delivery?
        fields += %i[water_demand_confirmed]
        fields += %i[water_planned_20l water_planned_12l] unless @stop&.persisted? ? @stop.catalog_only? : current_company.water_catalog_only?
      else
        fields += %i[remito_number merchandise_summary packages_count weight_kg amount_to_collect]
        fields += %i[water_planned_20l water_planned_12l] if current_company.water_enabled?
      end
      params.require(:stop).permit(*fields)
    end

    def apply_water_prices(stop)
      return unless current_company.water_enabled?
      return if current_company.water_catalog_only? && (stop.new_record? || stop.catalog_only?)

      customer = current_company.customers.find_by(id: stop.customer_id) if stop.new_record? && current_company.water_delivery?
      price_20l = customer ? CustomerProducts::PriceResolver.historical(customer: customer, size: 20) : current_company.water_price_20l
      price_12l = customer ? CustomerProducts::PriceResolver.historical(customer: customer, size: 12) : current_company.water_price_12l
      if stop.new_record? || !current_company.water_delivery?
        stop.water_unit_price_20l ||= price_20l
        stop.water_unit_price_12l ||= price_12l
      end
      if stop.water_planned_20l.positive? || stop.water_planned_12l.positive?
        stop.amount_to_collect = stop.water_planned_20l * stop.water_unit_price_20l.to_d +
          stop.water_planned_12l * stop.water_unit_price_12l.to_d
      elsif current_company.water_delivery?
        stop.amount_to_collect = 0
      end
    end
  end
end
