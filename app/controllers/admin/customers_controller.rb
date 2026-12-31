module Admin
  class CustomersController < BaseController
    before_action :set_customer, only: %i[edit update toggle_active water_balance correct_water_balance]

    def index
      return head :not_found if request.format.csv?

      @query = params[:q].to_s.strip
      @query = "" if @query.length < 3
      @sort = %w[created_at name locality].include?(params[:sort].to_s) ? params[:sort].to_s : "created_at"
      @direction = %w[asc desc].include?(params[:direction].to_s) ? params[:direction].to_s : (@sort == "created_at" ? "desc" : "asc")
      scope = current_company.customers.search(@query)
      @account_filter = params[:account].presence_in(%w[debt credit pending transfers]) if current_company.water_delivery?
      if @account_filter
        totals = current_company.water_account_entries.select("customer_id, SUM(amount) AS balance").group(:customer_id).to_sql
        scope = scope.joins("LEFT JOIN (#{totals}) account_totals ON account_totals.customer_id = customers.id")
        scope = case @account_filter
        when "debt" then scope.where("customers.water_account_opening_known AND COALESCE(account_totals.balance, 0) > 0")
        when "credit" then scope.where("customers.water_account_opening_known AND COALESCE(account_totals.balance, 0) < 0")
        when "pending" then scope.where(water_account_opening_known: false)
        when "transfers" then scope.where(id: current_company.water_payments.where(method: "transfer", status: "pending").select(:customer_id))
        end
      end
      @recurrence = %w[with without].include?(params[:recurrence]) ? params[:recurrence] : "all"
      @container_filter = params[:containers] if current_company.water_delivery? && %w[known unknown review reconcile recover increase].include?(params[:containers])
      schedule_customers = current_company.customer_schedules.active.select(:customer_id)
      scope = scope.where(id: schedule_customers) if @recurrence == "with"
      scope = scope.where.not(id: schedule_customers) if @recurrence == "without"
      if current_company.water_delivery? && @container_filter
        @filter_container_type = current_company.returnable_container_types.find(params[:container_type_id]) if params[:container_type_id].present?
        today = Time.current.in_time_zone(current_company.time_zone).to_date
        from = Date.iso8601(params[:from].to_s) rescue today.beginning_of_week(:monday)
        to = Date.iso8601(params[:to].to_s) rescue today
        from, to = today.beginning_of_week(:monday), today unless from <= to && from <= today && from >= today - 2.years
        @filter_from, @filter_to = from, to if %w[recover increase].include?(@container_filter)
        scope = scope.merge(ContainerBalances::Insights.new(company: current_company,
          from: from, to: to).scope_for(@container_filter, type_id: @filter_container_type&.id))
      end
      @total = scope.count
      @page = [ params[:page].to_i, 1 ].max
      @page = [ @page, [ (@total.to_f / 20).ceil, 1 ].max ].min
      sort_expression = case @sort
      when "name"
        customer_name = Customer.arel_table[:name]
        fallback_name = Arel::Nodes::NamedFunction.new("COALESCE", [
          Arel::Nodes::NamedFunction.new("NULLIF", [ customer_name, Arel::Nodes.build_quoted("") ]),
          Customer.arel_table[:street]
        ])
        Arel::Nodes::NamedFunction.new("LOWER", [ fallback_name ])
      when "locality"
        scope = scope.left_joins(:locality)
        Arel::Nodes::NamedFunction.new("LOWER", [ Locality.arel_table[:name] ])
      else
        Customer.arel_table[:created_at]
      end
      if @account_filter == "debt"
        sort_expression = Arel.sql("account_totals.balance")
        @direction = "desc"
      end
      sort_orders = [ sort_expression.public_send(@direction) ]
      if @sort == "locality"
        street_order = Arel::Nodes::NamedFunction.new("LOWER", [ Customer.arel_table[:street] ])
        sort_orders << street_order.public_send(@direction)
      end
      sort_orders << Customer.arel_table[:id].public_send(@sort == "created_at" ? @direction : "asc")
      @customers = scope.includes(:locality, :usual_driver, :customer_schedules)
        .order(*sort_orders).limit(20).offset((@page - 1) * 20)
      if current_company.water_delivery?
        @account_balances = current_company.water_account_entries.where(customer_id: @customers.map(&:id)).group(:customer_id).sum(:amount)
      end
    end

    def suggestions
      query = params[:q].to_s.strip
      customers = if query.length >= 3
        current_company.customers.search(query).includes(:locality).order(:name, :id).limit(8)
      else
        []
      end
      render json: customers.map { |customer| { name: customer.display_name, address: customer.full_address } }
    end

    def assign_usual_driver
      customers = current_company.customers.where(id: Array(params[:customer_ids]).reject(&:blank?).uniq)
      driver = current_company.drivers.active.find_by(id: params[:usual_driver_id])
      if customers.empty? || driver.nil?
        redirect_to admin_customers_path, alert: "Seleccioná clientes y un repartidor activo."
        return
      end

      customers.find_each do |customer|
        previous_usual_driver_id = customer.usual_driver_id
        customer.update!(usual_driver: driver)
        Planning::SyncCustomerFutureStops.new(customer: customer, previous_usual_driver_id: previous_usual_driver_id).call
      end
      redirect_to admin_customers_path, notice: "Repartidor habitual asignado a #{customers.count} clientes."
    end

    def new
      return redirect_to admin_customers_path(nuevo: 1) unless turbo_frame_request?

      @customer = current_company.customers.new(
        active: true,
        time_window_mode: "any",
        locality: current_company.depot_locality
      )
      load_form_collections
      render layout: false
    end

    def create
      @customer = current_company.customers.new(customer_params)
      opening = water_opening_selection
      apply_location_flags(@customer)
      normalize_customer_time_window(@customer)

      saved = false
      ActiveRecord::Base.transaction do
        saved = save_customer_and_schedules(@customer)
        if saved
          save_initial_containers!
          if opening
            amount = (opening[:water_opening_debt] || 0).to_d - (opening[:water_opening_credit] || 0).to_d
            @customer.water_account_entries.create!(company: current_company, actor: current_user,
              kind: "opening", amount: amount, reason: "Saldo inicial al crear el cliente") unless amount.zero?
            @customer.update!(water_account_opening_known: true)
          end
        else
          raise ActiveRecord::Rollback
        end
      end

      if saved
        DriverCustomerGeocodingJob.perform_later(@customer.id) if @customer.location_status == "unlocated"
        Planning::SyncCustomerToday.new(customer: @customer).call
        redirect_to admin_customers_path, notice: "Cliente guardado correctamente."
      else
        load_form_collections
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    rescue ArgumentError, ContainerBalances::SetBalance::InvalidBalance, ActiveRecord::RecordInvalid => e
      @customer = current_company.customers.new(customer_params) if @customer.persisted? && !current_company.customers.exists?(id: @customer.id)
      @customer.errors.add(:base, e.message)
      load_form_collections
      render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
    end

    def edit
      load_form_collections
      load_edit_water_context
      render layout: false if turbo_frame_request?
    end

    def update
      previous_usual_driver_id = @customer.usual_driver_id
      @customer.assign_attributes(customer_params)
      apply_location_flags(@customer)
      normalize_customer_time_window(@customer)

      if save_customer_and_schedules(@customer)
        if @customer.location_status == "unlocated" &&
            (@customer.saved_change_to_street? || @customer.saved_change_to_street_number? || @customer.saved_change_to_locality_id?)
          DriverCustomerGeocodingJob.perform_later(@customer.id)
        end
        Planning::SyncCustomerFutureStops.new(
          customer: @customer,
          previous_usual_driver_id: previous_usual_driver_id
        ).call
        Planning::SyncCustomerToday.new(customer: @customer).call
        routes = current_company.delivery_routes.joins(:stops)
          .where(stops: { customer_id: @customer.id, status: "pending" })
          .where("delivery_routes.scheduled_date >= ?", Time.current.in_time_zone(current_company.time_zone).to_date)
          .where(status: %w[draft published in_progress]).distinct.to_a
        Planning::RefreshRoutes.call(routes: routes)
        route = current_company.delivery_routes.joins(:stops).find_by(id: params[:planning_route_id], stops: { customer_id: @customer.id }) if params[:planning_route_id].present?
        target = route ? admin_planning_path(date: route.scheduled_date, route_id: route.id) : admin_customers_path
        redirect_to target, notice: "Cliente actualizado."
      else
        load_form_collections
        load_edit_water_context
        render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def toggle_active
      @customer.update_column(:active, !@customer.active?)
      Planning::SyncCustomerFutureStops.new(
        customer: @customer,
        previous_usual_driver_id: @customer.usual_driver_id
      ).call
      Planning::SyncCustomerToday.new(customer: @customer).call if @customer.active?
      redirect_to admin_customers_path, notice: @customer.active? ? "Cliente activado." : "Cliente desactivado."
    end

    def water_balance
      return head :not_found unless current_company.water_delivery?
      @container_types = current_company.returnable_container_types.order(:name, :id).to_a
      @container_balances = @customer.customer_container_balances.index_by(&:returnable_container_type_id)
      @latest_container_movement_ids = @customer.water_container_movements.group(:returnable_container_type_id).maximum(:id)
      @movements = @customer.water_container_movements.includes(:actor, :returnable_container_type, :stop)
      @movements = @movements.where(returnable_container_type_id: current_company.returnable_container_types.find(params[:container_type_id]).id) if params[:container_type_id].present?
      @page = [ params[:page].to_i, 1 ].max
      @has_more = @movements.offset(@page * 50).exists?
      @movements = @movements.order(created_at: :desc, id: :desc).limit(50).offset((@page - 1) * 50)
    end

    def correct_water_balance
      return head :not_found unless current_company.water_delivery?
      type = current_company.returnable_container_types.find(params[:container_type_id])
      ContainerBalances::SetBalance.call(customer: @customer, type: type, quantity: params[:new_balance],
        actor: current_user, reason: params[:reason],
        expected_movement_id: params[:expected_movement_ids]&.fetch(type.id.to_s, nil))
      redirect_to water_balance_admin_customer_path(@customer), notice: "Saldo de envases registrado."
    rescue ContainerBalances::SetBalance::InvalidBalance, ActiveRecord::RecordInvalid => e
      redirect_to water_balance_admin_customer_path(@customer), alert: e.message
    end

    # Consulta puntual a LocationIQ al completar el domicilio.
    def geocode_lookup
      locality = current_company.service_localities.find_by(id: params[:locality_id])
      if params[:street].blank? || locality.blank?
        render json: { error: "Completá calle y localidad antes de buscar." }, status: :unprocessable_entity
        return
      end

      client = Geocoding::LocationiqClient.new
      unless client.configured?
        render json: { error: "La búsqueda de ubicaciones no está disponible. Podés marcar el punto en el mapa." }, status: :service_unavailable
        return
      end

      candidates = client.search_address(
        street: params[:street],
        street_number: params[:street_number],
        locality: locality,
        limit: 5
      )

      render json: {
        candidates: Geocoding::CandidateSelection.display(candidates).map { |candidate| candidate.to_h.merge(token: Geocoding::LocationToken.issue(
          candidate: candidate, street: params[:street], street_number: params[:street_number], locality_id: locality.id,
          company_id: current_company.id)) },
        locality_center: locality.coordinates
      }
    rescue Geocoding::LocationiqClient::RateLimitError
      render json: { error: "El buscador de domicilios está ocupado. Probá de nuevo en unos minutos o marcá el punto en el mapa." }, status: :service_unavailable
    rescue Geocoding::LocationiqClient::TemporaryError
      render json: { error: "No se pudo consultar el buscador de domicilios. Probá de nuevo o marcá el punto en el mapa." }, status: :service_unavailable
    end

    private

    def load_edit_water_context
      return unless current_company.water_delivery?

      @last_purchase = current_company.stop_product_lines.joins(:stop)
        .where(stops: { customer_id: @customer.id }, operational: true)
        .where("stop_product_lines.delivered_quantity > 0").maximum("stops.scheduled_date")
      @account_balance = @customer.water_account_balance
      @recent_stops = current_company.stops.where(customer: @customer).order(scheduled_date: :desc, id: :desc).limit(25)
    end

    def set_customer
      @customer = current_company.customers.find(params[:id])
    end

    def load_form_collections
      @service_provinces = current_company.service_province_names
      selected = params[:customer_province].presence || @customer.locality&.province_name
      @province = @service_provinces.include?(selected) ? selected : current_company.province_name
      @localities = Locality.for_province(@province)
      @drivers = current_company.drivers.order(active: :desc, name: :asc)
      @catalog_products = current_company.products.current.order(:position, :name).to_a if current_company.water_delivery?
      @container_types = current_company.returnable_container_types.order(:name, :id).to_a if current_company.water_delivery?
    end

    def customer_params
      params.require(:customer).permit(
        :name, :external_code, :phone, :street, :street_number, :address_details, :container_note, :locality_id,
        :latitude, :longitude, :location_precision,
        :usual_driver_id,
        :time_window_mode, :preferred_time, :window_start, :window_end,
        *(current_company.water_delivery? ? [] : [ :default_packages_count, :default_weight_kg ]), :notes, :active,
        *(current_company.water_enabled? ? [ :water_usual_20l, :water_usual_12l ] : [])
      )
    end

    def save_initial_containers!
      return unless current_company.water_delivery? && params[:initial_containers].respond_to?(:each_pair)
      params[:initial_containers].each_pair do |id, raw|
        next if raw.to_s.strip.empty?
        type = current_company.returnable_container_types.find(id)
        ContainerBalances::SetBalance.call(customer: @customer, type: type, quantity: raw,
          actor: current_user, reason: "Cantidad inicial declarada al incorporar el cliente")
      end
    end

    def water_opening_selection
      return water_opening_amounts unless current_company.water_delivery?

      incorporation = params[:water_incorporation].presence || "new"
      raise ArgumentError, "Elegí cómo incorporás al cliente." unless %w[new existing].include?(incorporation)

      if incorporation == "new"
        @customer.water_account_opening_known = true
        return nil
      end

      account = params[:water_account_status].presence || (params[:water_opening_known] == "1" ? "legacy" : "pending")
      raise ArgumentError, "Elegí el estado de la cuenta corriente." unless %w[none debt credit pending legacy].include?(account)

      @customer.container_note = @customer.container_note.to_s.strip.presence

      opening = case account
      when "none" then { water_opening_debt: nil, water_opening_credit: nil }
      when "debt", "credit"
        amount = params[:water_opening_amount]
        values, error = Imports::WaterOpeningAmounts.parse({ "water_opening_#{account}".to_sym => amount }, enabled: true)
        raise ArgumentError, error if error
        raise ArgumentError, "Ingresá un importe mayor a cero y menor a 10.000.000.000." unless values["water_opening_#{account}".to_sym]&.between?(0.01, 9_999_999_999.99)
        values
      when "legacy" then water_opening_amounts
      end
      opening
    end

    def water_opening_amounts
      return nil unless current_company.water_delivery? && params[:water_opening_known] == "1"

      values, error = Imports::WaterOpeningAmounts.parse({
        water_opening_debt: params[:water_opening_debt],
        water_opening_credit: params[:water_opening_credit]
      }, enabled: true)
      raise ArgumentError, error if error

      values
    end

    def apply_location_flags(customer)
      token = params[:geocoded_location_token].presence
      verified = Geocoding::LocationToken.read(token, street: customer.street,
        street_number: customer.street_number, locality_id: customer.locality_id, company_id: current_company.id) if token
      address_changed = customer.new_record? || customer.will_save_change_to_street? ||
        customer.will_save_change_to_street_number? || customer.will_save_change_to_locality_id?
      verified = nil if customer.location_manually_confirmed? && !address_changed
      selected_manually = if current_company.water_delivery?
        params[:manual_location_selected] == "1"
      else
        params[:confirm_location] == "1"
      end
      if verified && !selected_manually
        customer.assign_attributes(latitude: verified[:latitude], longitude: verified[:longitude],
          location_status: verified[:status], location_precision: verified[:precision],
          location_manually_confirmed: false,
          location_confirmed_at: (Time.current if verified[:status] == "confirmed"))
        customer.location_confirmed_for_address = true
        return
      end
      unless selected_manually
        if address_changed
          customer.assign_attributes(latitude: nil, longitude: nil, location_precision: nil)
        elsif customer.will_save_change_to_latitude? || customer.will_save_change_to_longitude?
          customer.assign_attributes(latitude: customer.attribute_in_database("latitude"),
            longitude: customer.attribute_in_database("longitude"),
            location_precision: customer.attribute_in_database("location_precision"))
        end
      end
      customer.location_confirmed_for_address = selected_manually
      if current_company.water_delivery?
        if customer.latitude.blank? || customer.longitude.blank?
          customer.location_status = "unlocated"
          customer.location_precision = nil
          customer.location_manually_confirmed = false
          customer.location_confirmed_at = nil
        elsif selected_manually
          customer.location_status = "confirmed"
          customer.location_precision = "manual"
          customer.location_manually_confirmed = true
          customer.location_confirmed_at ||= Time.current
        elsif customer.new_record? || customer.will_save_change_to_latitude? || customer.will_save_change_to_longitude?
          customer.location_status = "needs_review"
          customer.location_manually_confirmed = false
          customer.location_confirmed_at = nil
        end
        return
      end

      if customer.latitude.present? && customer.longitude.present? && customer.location_confirmed_for_address
        customer.location_status = "confirmed"
        customer.location_precision = "manual"
        customer.location_manually_confirmed = true
        customer.location_confirmed_at ||= Time.current
      elsif customer.latitude.present? && customer.longitude.present? && (customer.new_record? || customer.will_save_change_to_latitude? || customer.will_save_change_to_longitude?)
        customer.location_status = "needs_review"
        customer.location_manually_confirmed = false
        customer.location_confirmed_at = nil
      elsif customer.latitude.blank? || customer.longitude.blank?
        customer.location_status = "unlocated"
        customer.location_precision = nil
        customer.location_manually_confirmed = false
        customer.location_confirmed_at = nil
      end
    end

    def normalize_customer_time_window(customer)
      if effective_work_mode == "visit"
        customer.time_window_mode = "any"
        customer.preferred_time = nil
        customer.window_start = nil
        customer.window_end = nil
        return
      end

      return unless params[:customer]&.key?(:time_window_mode) || customer.new_record?

      customer.time_window_mode = customer.time_window_mode.presence || "any"
      customer.preferred_time = nil unless customer.time_window_mode == "preferred"
      unless customer.time_window_mode == "window"
        customer.window_start = nil
        customer.window_end = nil
      end
    end

    def effective_work_mode
      if params[:work_mode].present?
        params[:work_mode] == "one_off" ? "one_off" : "visit"
      elsif params.key?(:schedule_weekdays)
        selected_weekdays_param.any? ? "visit" : "one_off"
      end
    end

    def selected_weekdays_param
      Array(params[:schedule_weekdays]).map(&:to_i).select { |d| d.between?(1, 7) }.uniq.sort
    end

    def save_customer_and_schedules(customer)
      mode = effective_work_mode
      if mode == "visit" && selected_weekdays_param.empty?
        customer.valid?
        customer.errors.add(:base, "Elegí al menos un día de visita.")
        return false
      end

      saved = false
      ActiveRecord::Base.transaction do
        unless customer.save && sync_schedules(customer, mode)
          raise ActiveRecord::Rollback
        end
        if params[:customer_products_present] == "1"
          begin
            raise CustomerProducts::UpdateConfiguration::InvalidInput, "La configuración sólo está disponible para reparto de agua." unless current_company.water_delivery?
            rows = params.permit(usual_products: [ :product_id, :quantity ])
            CustomerProducts::UpdateConfiguration.call(customer: customer, usual_rows: rows[:usual_products], price_rows: [])
          rescue CustomerProducts::UpdateConfiguration::InvalidInput, ActiveRecord::RecordInvalid => e
            customer.errors.add(:base, e.message)
            raise ActiveRecord::Rollback
          end
        end
        saved = true
      end
      saved
    end

    def sync_schedules(customer, mode = effective_work_mode)
      return true if mode.nil?

      if mode == "one_off"
        customer.customer_schedules.where(active: true).find_each do |sched|
          sched.update!(active: false)
        end
        return true
      end

      selected_weekdays = selected_weekdays_param
      interval = params[:schedule_interval_weeks].to_i == 2 ? 2 : 1
      starts_on = begin
        Date.parse(params[:schedule_starts_on].to_s)
      rescue ArgumentError
        Date.current
      end

      rules_param = params[:schedule_rules]
      existing = customer.customer_schedules.index_by(&:weekday)

      selected_weekdays.each do |day|
        sched = existing[day] || customer.customer_schedules.new(company: current_company, weekday: day)
        rule = rules_param.respond_to?(:[]) ? rules_param[day.to_s] : nil
        sched.interval_weeks = rule&.key?(:interval_weeks) ? rule[:interval_weeks].to_i : interval
        sched.starts_on ||= starts_on
        sched.starts_on = starts_on if params[:schedule_starts_on].present?
        sched.active = true

        if rules_param.respond_to?(:[]) && (rule = rules_param[day.to_s]).present?
          if rule[:next_visit].present?
            next_visit = Date.iso8601(rule[:next_visit])
            if next_visit.cwday != day
              customer.errors.add(:base, "La próxima visita debe coincidir con el día elegido.")
              return false
            end
            sched.starts_on = next_visit
          end
          sched.usual_driver_id = rule[:usual_driver_id].presence if rule.key?(:usual_driver_id)
          sched.usual_order = rule[:usual_order].presence if rule.key?(:usual_order)
          t_mode = TimeWindowable::TIME_WINDOW_MODES.include?(rule[:time_window_mode].to_s) ? rule[:time_window_mode].to_s : "any"
          sched.time_window_mode = t_mode
          sched.preferred_time = t_mode == "preferred" ? rule[:preferred_time].presence : nil
          sched.window_start = t_mode == "window" ? rule[:window_start].presence : nil
          sched.window_end = t_mode == "window" ? rule[:window_end].presence : nil
        elsif sched.new_record?
          sched.time_window_mode ||= "any"
        end

        unless sched.save
          customer.errors.add(:base, "#{CustomerSchedule::WEEKDAYS[day]}: #{sched.errors.full_messages.to_sentence}")
          return false
        end
      end

      (existing.keys - selected_weekdays).each do |removed_day|
        existing[removed_day].update!(active: false) if existing[removed_day].active?
      end

      true
    end
  end
end
