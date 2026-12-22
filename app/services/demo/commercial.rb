module Demo
  class Commercial
    NAME = "DEMO · Alimentos y Bebidas Zona Sur".freeze
    LOCALITY_IDS = %w[0649001001 06490010 0649001004 0602801001 06658010].freeze
    STREETS = [ "San Martín", "Belgrano", "Mitre", "Sarmiento", "Rivadavia", "Moreno", "Alsina", "Lavalle" ].freeze
    GOODS = [ "Bebidas", "Alimentos secos", "Lácteos", "Insumos gastronómicos" ].freeze
    WATER_NAME = "Aguas del Sur — Demo RutaHoy".freeze
    PROFILES = {
      "general" => { name: NAME, locality_ids: LOCALITY_IDS, routes: 5, customers: 150 },
      "water" => { name: WATER_NAME, locality_ids: [ "0602801001" ], routes: 3, customers: 90 }
    }.freeze

    def self.profile_for!(name)
      PROFILES.fetch(name.to_s) { raise ArgumentError, "Perfil de demo desconocido: #{name}" }
    end

    def self.demo_company?(company)
      company.demo? && PROFILES.values.any? { |profile| profile[:name] == company.name }
    end

    def self.prepare!(admin_email:, admin_password:, driver_password:, profile: "general")
      scenario = profile_for!(profile)
      water = profile.to_s == "water"
      raise ArgumentError, "Indicá credenciales demo individuales." if [ admin_email, admin_password, driver_password ].any?(&:blank?)
      raise ArgumentError, "Usá claves diferentes para administración y repartidores." if admin_password == driver_password
      raise ArgumentError, "Ya existe una empresa demo; reinicializala con demo:reset." if Company.where(demo: true).exists? || Company.where(name: PROFILES.values.map { |item| item[:name] }).exists?

      Company.transaction do
        localities = scenario[:locality_ids].map { |id| Locality.find_by!(georef_id: id) }
        depot = water ? localities.first : localities[1]
        company = Company.create!(
          name: scenario[:name], demo: true, province_name: "Buenos Aires",
          business_type: water ? "water_delivery" : "general_delivery",
          water_price_20l: water ? 7000 : nil, water_price_12l: water ? 5000 : nil,
          depot_street: water ? "Avenida Espora" : "Av. Hipólito Yrigoyen", depot_street_number: water ? "1300" : "8500",
          depot_locality: depot, depot_latitude: depot.latitude,
          depot_longitude: depot.longitude, depot_location_confirmed: false,
          default_departure_time: "08:00", default_service_minutes: water ? 12 : 10, return_to_depot: true
        )
        admin = company.users.create!(name: "Administración demo", email_address: admin_email,
          password: admin_password, password_confirmation: admin_password, role: "admin")
        vehicles = scenario[:routes].times.map do |index|
          company.vehicles.create!(name: "Utilitario #{index + 1}", license_plate: "DEM#{index + 1}00",
            vehicle_type: "van", capacity_packages: water ? 120 : 160, capacity_weight_kg: water ? 1200 : 1000)
        end
        drivers = scenario[:routes].times.map do |index|
          company.users.create!(name: "Repartidor demo #{index + 1}",
            email_address: "chofer#{index + 1}@demo.rutahoy.test",
            password: driver_password, password_confirmation: driver_password,
            role: "driver", color: User::DRIVER_COLORS[index], usual_vehicle: vehicles[index])
        end

        today = Time.use_zone(company.time_zone) { Date.current }
        routes = scenario[:routes].times.map do |index|
          company.delivery_routes.create!(scheduled_date: today, driver: drivers[index], vehicle: vehicles[index],
            departure_time: "08:00", status: "draft")
        end

        scenario[:customers].times do |index|
          group = index % scenario[:routes]
          locality = water ? localities.first : localities[group]
          latitude, longitude = if water
            water_coordinates(group, index / scenario[:routes])
          else
            [ locality.latitude.to_f + (((index * 7) % 17) - 8) * 0.00045,
              locality.longitude.to_f + (((index * 11) % 17) - 8) * 0.00045 ]
          end
          goods, packages, weight, amount = water ? [ nil, nil, nil, nil ] : [ GOODS[index % GOODS.size], 2 + index % 5, nil, 3500 + index * 90 ]
          quantities = water ? water_quantities(index) : [ 0, 0 ]
          customer = company.customers.create!(
            name: water ? water_customer_name(index) : "Comercio ficticio #{format('%03d', index + 1)}",
            external_code: "DEMO-C#{format('%03d', index + 1)}",
            phone: water ? nil : "11#{format('%08d', 40_000_000 + index)}",
            street: water ? water_street(group, index / scenario[:routes]) : STREETS[(index / 5) % STREETS.size],
            street_number: water ? (900 + (index / 3) * 20).to_s : (100 + index * 13).to_s,
            locality: locality, latitude: latitude, longitude: longitude,
            location_status: "confirmed", usual_driver: drivers[group],
            default_packages_count: water ? nil : packages, default_weight_kg: water ? nil : weight,
            water_usual_20l: quantities[0], water_usual_12l: quantities[1],
            time_window_mode: water && index % 4 == 0 ? "morning" : "any",
            notes: water ? nil : (index % 11 == 0 ? "Coordinar descarga con el encargado" : nil)
          )
          if water
            Water::AdjustBalance.new(customer: customer, size_liters: 20, new_balance: 2,
              actor: admin, reason: "Saldo inicial ficticio de envases", kind: "initial").call
            Water::AdjustBalance.new(customer: customer, size_liters: 12, new_balance: 1,
              actor: admin, reason: "Saldo inicial ficticio de envases", kind: "initial").call
            customer.update!(water_account_opening_known: true)
          end
          schedule = if index < (water ? 72 : 100)
            company.customer_schedules.create!(customer: customer, weekday: today.cwday,
              interval_weeks: index % 7 == 0 ? 2 : 1, starts_on: today)
          end
          position = index / scenario[:routes] + 1
          status = water ? "pending" : stop_status(group, position)
          collected = !water && status == "delivered" ? amount : nil
          stop = company.stops.create!(
            scheduled_date: today, delivery_route: routes[group], customer: customer,
            customer_schedule: schedule, position: position, status: status,
            remito_number: water ? nil : "DEMO-#{today.strftime('%Y%m%d')}-#{format('%03d', index + 1)}",
            merchandise_summary: water ? nil : goods, packages_count: water ? nil : packages, weight_kg: water ? nil : weight,
            amount_to_collect: water ? nil : amount,
            water_planned_20l: quantities[0], water_planned_12l: quantities[1],
            water_unit_price_20l: water ? company.water_price_20l : nil,
            water_unit_price_12l: water ? company.water_price_12l : nil,
            water_demand_confirmed: water,
            collected_amount: collected,
            payment_method: collected.to_i.positive? ? (index.even? ? "cash" : "transfer") : nil,
            failure_reason: status == "not_delivered" ? failure_reason(position) : nil,
            driver_notes: status == "not_delivered" ? "Avisar a administración" : nil,
            rescheduled_to_date: status == "rescheduled" ? today + 1 : nil,
            completed_at: status == "pending" ? nil : Time.current,
            closed_by: status == "pending" ? nil : drivers[group]
          )
          create_incident!(company, admin, routes[group], stop, position) if !water && group.zero? && status == "not_delivered"
        end

        unless water
          multi_stop = routes[3].stops.order(:position).first
          multi_stop.update!(remito_number: nil)
          first_packages = 2
          [ [ "R-DEMO-A", first_packages, 1800 ], [ "R-DEMO-B", multi_stop.packages_count - first_packages, multi_stop.amount_to_collect - 1800 ] ].each_with_index do |(remito, packages, amount), index|
            company.deliveries.create!(customer: multi_stop.customer, stop: multi_stop,
              scheduled_date: today, external_code: "DEMO-#{today.strftime('%Y%m%d')}-MULTI-#{index + 1}",
              remito_number: remito, packages_count: packages, amount_to_collect: amount)
          end
        end

        routes.each_with_index do |route, index|
          route.recalculate_estimates!
          attrs = if water
            case index
            when 0, 2 then { status: "published", published_at: Time.current }
            else { status: "draft" }
            end
          else
            case index
            when 0 then { status: "in_progress", published_at: Time.current, started_at: Time.current }
            when 1, 2 then { status: "published", published_at: Time.current }
            when 4 then { status: "completed", published_at: Time.current, started_at: Time.current, completed_at: Time.current }
            else { status: "draft" }
            end
          end
          route.update!(attrs)
        end

        if water
          prepare_water_closures!(routes, today)
          Water::RecordPayment.new(customer: routes[1].stops.find_by!(position: 1).customer,
            actor: admin, amount: 3000, method: "cash", source: "office").call
          Water::AdjustAccount.new(customer: routes[1].stops.find_by!(position: 2).customer,
            actor: admin, amount: 4500, direction: "debit",
            reason: "Deuda ficticia anterior a la visita", office_request_id: SecureRandom.uuid).call
        end

        create_import_preview!(company, admin, localities) unless water
        company
      end
    end

    def self.reset!(company_id:, confirmation:)
      company = Company.find(company_id)
      unless demo_company?(company) && confirmation == "REINICIAR DEMO #{company.id}"
        raise ArgumentError, "Reinicio denegado: verificá marca demo, nombre e identificador de confirmación."
      end

      Company.transaction do
        company.update!(support_allowed_until: nil, support_authorized_by: nil)
        access_ids = SupportAccess.where(company_id: company.id).pluck(:id)
        SupportAction.where(support_access_id: access_ids).delete_all
        SupportAccess.where(id: access_ids).delete_all
        company.incidents.destroy_all
        company.customer_imports.destroy_all
        company.delivery_imports.destroy_all
        WaterAccountEntry.where(company_id: company.id).delete_all
        WaterPayment.where(company_id: company.id).delete_all
        WaterContainerMovement.where(company_id: company.id).delete_all
        company.deliveries.destroy_all
        company.sync_operations.destroy_all
        company.stop_evidences.destroy_all
        company.stops.destroy_all
        company.customer_schedules.destroy_all
        company.delivery_routes.destroy_all
        company.customers.destroy_all
        company.users.destroy_all
        company.vehicles.destroy_all
        company.destroy!
      end
    end

    def self.stop_status(group, position)
      return "delivered" if group == 4
      return "pending" unless group.zero?
      return "delivered" if position <= 12
      return "not_delivered" if position <= 16

      "pending"
    end

    def self.failure_reason(position)
      %w[absent closed rejected address_not_found][(position - 13) % 4]
    end

    def self.water_coordinates(group, position)
      centers = [ [ -34.7895, -58.3885 ], [ -34.7980, -58.3820 ], [ -34.8050, -58.3950 ] ]
      latitude, longitude = centers.fetch(group)
      [ latitude + ((position / 6) - 2) * 0.0015,
        longitude + ((position % 6) - 2.5) * 0.0014 ]
    end

    def self.water_street(group, position)
      [ %w[Somellera Rosales Canale], [ "Esteban Adrogué", "Bartolomé Mitre", "Avenida Espora" ],
        [ "Amenedo", "Francisco Seguí", "Diagonal Almirante Brown" ] ].fetch(group).fetch(position % 3)
    end

    def self.water_customer_name(index)
      kind = [ "Hogar", "Comercio", "Oficina", "Consultorio" ][index % 4]
      "#{kind} ficticio #{format('%03d', index + 1)}"
    end

    def self.water_quantities(index)
      [ [ 2, 0 ], [ 0, 1 ], [ 3, 0 ], [ 1, 1 ] ][index % 4]
    end

    def self.prepare_water_closures!(routes, today)
      [ 0, 2 ].each do |group|
        routes[group].stops.order(:position).each do |stop|
          position = stop.position
          next if group.zero? && position > 9

          status = water_stop_status(group, position)
          delivered_20l = status == "partially_delivered" ? [ stop.water_planned_20l - 1, 0 ].max : (status == "delivered" ? stop.water_planned_20l : 0)
          delivered_12l = status == "partially_delivered" ? stop.water_planned_12l : (status == "delivered" ? stop.water_planned_12l : 0)
          pending_20l = status == "partially_delivered" ? stop.water_planned_20l - delivered_20l : 0
          pending_12l = status == "partially_delivered" ? stop.water_planned_12l - delivered_12l : 0
          sale = delivered_20l * stop.water_unit_price_20l + delivered_12l * stop.water_unit_price_12l
          payment = status == "delivered" ? (position % 4 == 0 ? sale / 2 : sale) : (status == "partially_delivered" ? sale / 2 : 0)
          method = position.even? ? "cash" : "transfer"
          payload = {
            payload_version: 2, stop_id: stop.id, status: status,
            water_visit_version: stop.water_visit_version,
            water_delivered_20l: delivered_20l, water_delivered_12l: delivered_12l,
            water_returned_20l: status == "delivered" && position.even? ? 1 : 0,
            water_returned_12l: status == "delivered" && position % 3 == 0 ? 1 : 0,
            water_pending_20l: pending_20l, water_pending_12l: pending_12l,
            payments: { method => payment },
            transfer_reference: method == "transfer" && payment.positive? ? "DEMO-TR-#{stop.id}" : nil,
            failure_reason: status == "not_delivered" ? "absent" : nil,
            driver_notes: case status
                          when "partially_delivered" then "Faltó un bidón; reprogramado"
                          when "not_delivered" then "Cliente ausente; volver a coordinar"
                          when "rescheduled" then "Cliente pidió reagendar la visita"
                          end,
            rescheduled_to_date: %w[partially_delivered rescheduled].include?(status) ? today + 1 : nil
          }
          result = DriverSync::ProcessOperation.new(user: routes[group].driver,
            params: { operation_id: SecureRandom.uuid, action: "close_stop", payload: payload }).call
          raise "No se pudo preparar la visita demo ##{stop.id}: #{result.operation.error_message}" unless result.operation.status == "applied"
        end
      end
    end

    def self.water_stop_status(group, position)
      return "pending" if group == 1
      return "pending" if group.zero? && position > 9
      return "delivered" if group.zero?
      return "partially_delivered" if position == 5
      return "not_delivered" if position == 13
      return "rescheduled" if position == 16

      "delivered"
    end

    def self.create_incident!(company, admin, route, stop, position)
      cause_code = { "absent" => "absent", "closed" => "closed", "rejected" => "reject", "address_not_found" => "address" }.fetch(stop.failure_reason)
      cause = company.incident_causes.find_by!(code: cause_code, category: "visit")
      resolved = position == 13 && company.name != WATER_NAME
      incident = company.incidents.create!(
        delivery_route: route, stop: stop, incident_cause: cause,
        reported_by: admin, reported_by_name: admin.name, reported_by_role: "admin",
        driver: route.driver, driver_name: route.driver.name, driver_color: route.driver_color,
        vehicle: route.vehicle, vehicle_label: route.vehicle.display_name,
        scheduled_date: route.scheduled_date, category: "visit", cause_name: cause.name,
        outcome: "not_delivered", status: resolved ? "resolved" : "open",
        notes: "Caso ficticio para demostración", reported_at: Time.current,
        resolved_at: resolved ? Time.current : nil
      )
      incident.incident_events.create!(company: company, actor: admin, actor_name: admin.name,
        kind: "reported", description: "Incidencia demo registrada", occurred_at: Time.current)
    end

    def self.create_import_preview!(company, admin, localities)
      batch = company.customer_imports.create!(uploaded_by: admin, status: "ready_for_review",
        total_rows: 5, processed_rows: 5)
      5.times do |index|
        locality = localities[index]
        batch.rows.create!(company: company, row_number: index + 2,
          raw_data: { "Nombre" => "Nuevo comercio ficticio #{index + 1}", "Calle" => "Belgrano", "Altura" => "#{300 + index * 20}", "Localidad" => locality.name },
          normalized_name: "Nuevo comercio ficticio #{index + 1}", normalized_street: "Belgrano",
          normalized_street_number: (300 + index * 20).to_s, locality: locality,
          latitude: locality.latitude, longitude: locality.longitude,
          location_status: "needs_review", geocode_notes: "Pin aproximado; revisar antes de confirmar")
      end
      batch.recalculate_counters!
    end
  end
end
