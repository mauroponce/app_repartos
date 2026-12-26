module Admin
  class CustomersController < BaseController
    before_action :set_customer, only: %i[edit update toggle_active water_balance correct_water_balance]

    def index
      @query = params[:q].to_s.strip
      @query = "" if @query.length < 3
      @sort = %w[created_at name locality].include?(params[:sort].to_s) ? params[:sort].to_s : "created_at"
      @direction = %w[asc desc].include?(params[:direction].to_s) ? params[:direction].to_s : (@sort == "created_at" ? "desc" : "asc")
      scope = current_company.customers.search(@query)
      @recurrence = %w[with without].include?(params[:recurrence]) ? params[:recurrence] : "all"
      schedule_customers = current_company.customer_schedules.active.select(:customer_id)
      scope = scope.where(id: schedule_customers) if @recurrence == "with"
      scope = scope.where.not(id: schedule_customers) if @recurrence == "without"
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
      sort_orders = [ sort_expression.public_send(@direction) ]
      if @sort == "locality"
        street_order = Arel::Nodes::NamedFunction.new("LOWER", [ Customer.arel_table[:street] ])
        sort_orders << street_order.public_send(@direction)
      end
      sort_orders << Customer.arel_table[:id].public_send(@sort == "created_at" ? @direction : "asc")
      @customers = scope.includes(:locality, :usual_driver, :created_by, customer_schedules: :usual_driver)
        .order(*sort_orders).limit(20).offset((@page - 1) * 20)
      if current_company.water_delivery?
        @account_balances = current_company.water_account_entries.where(customer_id: @customers.select(:id)).group(:customer_id).sum(:amount)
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
      @customer = current_company.customers.new(
        active: true,
        time_window_mode: "any",
        locality: current_company.depot_locality
      )
      load_form_collections
      render layout: false if turbo_frame_request?
    end

    def create
      @customer = current_company.customers.new(customer_params)
      initial_balances, opening = water_opening_selection
      apply_location_flags(@customer)
      normalize_customer_time_window(@customer)

      saved = false
      ActiveRecord::Base.transaction do
        saved = save_customer_and_schedules(@customer)
        if saved
          initial_balances.each do |size, balance|
            Water::AdjustBalance.new(customer: @customer, size_liters: size, new_balance: balance,
              actor: current_user, reason: "Envases declarados al incorporar el cliente", kind: "initial").call
          end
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
        redirect_to admin_customers_path, notice: "Cliente guardado correctamente."
      else
        load_form_collections
        render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    rescue Water::AdjustBalance::InvalidAdjustment, ArgumentError => e
      @customer.errors.add(:base, e.message)
      load_form_collections
      render :new, status: :unprocessable_entity, layout: !turbo_frame_request?
    end

    def water_balance
      raise ActiveRecord::RecordNotFound unless water_history_available?
      @container_types = current_company.returnable_container_types.order(:name).to_a if current_company.water_delivery?
      @container_balances = @customer.customer_container_balances.index_by(&:returnable_container_type_id) if current_company.water_delivery?
      scope = @customer.water_container_movements.includes(:actor, :stop, :returnable_container_type)
      scope = scope.where(returnable_container_type_id: current_company.returnable_container_types.find(params[:container_type_id]).id) if current_company.water_delivery? && params[:container_type_id].present?
      @movements = scope.order(created_at: :desc, id: :desc).limit(100)
    end

    def correct_water_balance
      raise ActiveRecord::RecordNotFound unless water_history_available?
      type = current_company.returnable_container_types.find(params[:container_type_id]) if current_company.water_delivery? && params[:container_type_id].present?
      Water::AdjustBalance.new(customer: @customer, size_liters: params[:size_liters], container_type: type,
        new_balance: params[:new_balance], actor: current_user, reason: params[:reason]).call
      redirect_to water_balance_admin_customer_path(@customer), notice: "Corrección de envases registrada."
    rescue Water::AdjustBalance::InvalidAdjustment => e
      redirect_to water_balance_admin_customer_path(@customer), alert: e.message
    end

    def edit
      load_form_collections
      render layout: false if turbo_frame_request?
    end

    def update
      previous_usual_driver_id = @customer.usual_driver_id
      @customer.assign_attributes(customer_params)
      apply_location_flags(@customer)
      normalize_customer_time_window(@customer)

      if save_customer_and_schedules(@customer)
        Planning::SyncCustomerFutureStops.new(
          customer: @customer,
          previous_usual_driver_id: previous_usual_driver_id
        ).call
        route = current_company.delivery_routes.joins(:stops).find_by(id: params[:planning_route_id], stops: { customer_id: @customer.id }) if params[:planning_route_id].present?
        target = route ? admin_planning_path(date: route.scheduled_date, route_id: route.id) : admin_customers_path
        redirect_to target, notice: "Cliente actualizado."
      else
        load_form_collections
        render :edit, status: :unprocessable_entity, layout: !turbo_frame_request?
      end
    end

    def toggle_active
      @customer.update_column(:active, !@customer.active?)
      Planning::SyncCustomerFutureStops.new(
        customer: @customer,
        previous_usual_driver_id: @customer.usual_driver_id
      ).call
      redirect_to admin_customers_path, notice: @customer.active? ? "Cliente activado." : "Cliente desactivado."
    end

    # Consulta puntual a LocationIQ (solo al presionar "Buscar en el mapa")
    def geocode_lookup
      locality = current_company.service_localities.find_by(id: params[:locality_id])
      if params[:street].blank? || locality.blank?
        render json: { error: "Completá calle y localidad antes de buscar." }, status: :unprocessable_entity
        return
      end

      client = Geocoding::LocationiqClient.new
      unless client.configured?
        render json: { error: "LOCATIONIQ_API_KEY no configurada. Podés marcar el punto directo en el mapa." }, status: :service_unavailable
        return
      end

      candidates = client.search_address(
        street: params[:street],
        street_number: params[:street_number],
        locality: locality,
        limit: 5
      )

      render json: {
        candidates: candidates.map(&:to_h),
        locality_center: locality.coordinates
      }
    end

    private

    def set_customer
      @customer = current_company.customers.find(params[:id])
    end

    def load_form_collections
      @service_provinces = current_company.service_province_names
      selected = params[:customer_province].presence || @customer.locality&.province_name
      @province = @service_provinces.include?(selected) ? selected : current_company.province_name
      @localities = Locality.for_province(@province)
      @drivers = current_company.drivers.order(active: :desc, name: :asc)
      @catalog_products = current_company.products.order(:position, :name).to_a if current_company.water_delivery?
    end

    def customer_params
      params.require(:customer).permit(
        :name, :external_code, :phone, :street, :street_number, :address_details, :locality_id,
        :latitude, :longitude,
        :usual_driver_id,
        :time_window_mode, :preferred_time, :window_start, :window_end,
        *(current_company.water_delivery? ? [] : [ :default_packages_count, :default_weight_kg ]), :notes, :active,
        *(current_company.water_enabled? ? [ :water_usual_20l, :water_usual_12l ] : [])
      )
    end

    def water_initial_balances
      return {} unless current_company.water_enabled?

      { 20 => params[:water_initial_20l], 12 => params[:water_initial_12l] }.transform_values do |raw|
        value = raw.blank? ? 0 : Integer(raw.to_s, 10)
        raise Water::AdjustBalance::InvalidAdjustment, "La cantidad de envases debe ser un entero entre 0 y 2.147.483.647." unless value.between?(0, 2_147_483_647)
        value
      end
    rescue ArgumentError
      raise Water::AdjustBalance::InvalidAdjustment, "La cantidad de envases debe ser un entero entre 0 y 2.147.483.647."
    end

    def water_opening_selection
      return [ water_initial_balances, water_opening_amounts ] unless current_company.water_delivery?

      incorporation = params[:water_incorporation].presence ||
        ((params.key?(:water_opening_known) || params.key?(:water_initial_20l) || params.key?(:water_initial_12l)) ? "existing" : "new")
      raise ArgumentError, "Elegí cómo incorporás al cliente." unless %w[new existing].include?(incorporation)

      if incorporation == "new"
        @customer.water_balance_20l_known = true
        @customer.water_balance_12l_known = true
        @customer.water_account_opening_known = true
        return [ {}, nil ]
      end

      containers = params[:water_containers_status].presence || "known"
      account = params[:water_account_status].presence || (params[:water_opening_known] == "1" ? "legacy" : "pending")
      raise ArgumentError, "Elegí el estado de los envases." unless %w[none known pending].include?(containers)
      raise ArgumentError, "Elegí el estado de la cuenta corriente." unless %w[none debt credit pending legacy].include?(account)

      if containers == "pending"
        @customer.water_balance_20l_known = false
        @customer.water_balance_12l_known = false
        balances = {}
      else
        balances = containers == "known" ? water_initial_balances : {}
      end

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
      [ balances, opening ]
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

    def water_history_available?
      current_company.water_enabled? || @customer.water_balance_20l.positive? || @customer.water_balance_12l.positive? ||
        @customer.water_container_movements.exists?
    end

    def apply_location_flags(customer)
      selected_manually = if current_company.water_delivery?
        params[:manual_location_selected] == "1"
      else
        params[:confirm_location] == "1"
      end
      customer.location_confirmed_for_address = selected_manually
      if current_company.water_delivery?
        if customer.latitude.blank? || customer.longitude.blank?
          customer.location_status = "unlocated"
          customer.location_manually_confirmed = false
          customer.location_confirmed_at = nil
        elsif selected_manually
          customer.location_status = "confirmed"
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
        customer.location_manually_confirmed = true
        customer.location_confirmed_at ||= Time.current
      elsif customer.latitude.present? && customer.longitude.present? && (customer.new_record? || customer.will_save_change_to_latitude? || customer.will_save_change_to_longitude?)
        customer.location_status = "needs_review"
        customer.location_manually_confirmed = false
        customer.location_confirmed_at = nil
      elsif customer.latitude.blank? || customer.longitude.blank?
        customer.location_status = "unlocated"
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
            rows = params.permit(usual_products: [ :product_id, :quantity ], special_prices: [ :product_id, :price ])
            CustomerProducts::UpdateConfiguration.call(customer: customer, usual_rows: rows[:usual_products], price_rows: rows[:special_prices])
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
        if rule&.key?(:usual_driver_id)
          driver_id = rule[:usual_driver_id].presence
          driver = current_company.drivers.find_by(id: driver_id) if driver_id
          if driver_id && !driver
            customer.errors.add(:base, "#{CustomerSchedule::WEEKDAYS[day]}: repartidor inválido.")
            return false
          end
          sched.usual_driver = driver
          sched.usual_order = rule[:usual_order].presence
        end
        sched.starts_on ||= starts_on
        sched.starts_on = starts_on if params[:schedule_starts_on].present?
        if rule&.[](:next_visit).present?
          begin
            next_visit = Date.iso8601(rule[:next_visit])
            raise ArgumentError unless next_visit.cwday == day
            sched.starts_on = next_visit
          rescue ArgumentError
            customer.errors.add(:base, "#{CustomerSchedule::WEEKDAYS[day]}: la próxima visita debe ser una fecha válida de ese día.")
            return false
          end
        end
        sched.active = true

        if rules_param.respond_to?(:[]) && (rule = rules_param[day.to_s]).present?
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
