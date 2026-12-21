module Demo
  class Commercial
    NAME = "DEMO · Alimentos y Bebidas Zona Sur".freeze
    LOCALITY_IDS = %w[0649001001 06490010 0649001004 0602801001 06658010].freeze
    STREETS = [ "San Martín", "Belgrano", "Mitre", "Sarmiento", "Rivadavia", "Moreno", "Alsina", "Lavalle" ].freeze
    GOODS = [ "Bebidas", "Alimentos secos", "Lácteos", "Insumos gastronómicos" ].freeze

    def self.prepare!(admin_email:, admin_password:, driver_password:)
      raise ArgumentError, "Indicá credenciales demo individuales." if [ admin_email, admin_password, driver_password ].any?(&:blank?)
      raise ArgumentError, "Usá claves diferentes para administración y repartidores." if admin_password == driver_password
      raise ArgumentError, "Ya existe una empresa demo; reinicializala con demo:reset." if Company.where(demo: true).exists? || Company.where(name: NAME).exists?

      Company.transaction do
        localities = LOCALITY_IDS.map { |id| Locality.find_by!(georef_id: id) }
        depot = localities[1]
        company = Company.create!(
          name: NAME, demo: true, province_name: "Buenos Aires",
          depot_street: "Av. Hipólito Yrigoyen", depot_street_number: "8500",
          depot_locality: depot, depot_latitude: depot.latitude,
          depot_longitude: depot.longitude, depot_location_confirmed: false,
          default_departure_time: "08:00", default_service_minutes: 10, return_to_depot: true
        )
        admin = company.users.create!(name: "Administración demo", email_address: admin_email,
          password: admin_password, password_confirmation: admin_password, role: "admin")
        vehicles = 5.times.map do |index|
          company.vehicles.create!(name: "Utilitario #{index + 1}", license_plate: "DEM#{index + 1}00",
            vehicle_type: "van", capacity_packages: 160, capacity_weight_kg: 1000)
        end
        drivers = 5.times.map do |index|
          company.users.create!(name: "Repartidor demo #{index + 1}",
            email_address: "chofer#{index + 1}@demo.rutahoy.test",
            password: driver_password, password_confirmation: driver_password,
            role: "driver", color: User::DRIVER_COLORS[index], usual_vehicle: vehicles[index])
        end

        today = Time.use_zone(company.time_zone) { Date.current }
        routes = 5.times.map do |index|
          company.delivery_routes.create!(scheduled_date: today, driver: drivers[index], vehicle: vehicles[index],
            departure_time: "08:00", status: "draft")
        end

        150.times do |index|
          group = index % 5
          locality = localities[group]
          latitude = locality.latitude.to_f + (((index * 7) % 17) - 8) * 0.00045
          longitude = locality.longitude.to_f + (((index * 11) % 17) - 8) * 0.00045
          customer = company.customers.create!(
            name: "Comercio ficticio #{format('%03d', index + 1)}",
            external_code: "DEMO-C#{format('%03d', index + 1)}",
            phone: "11#{format('%08d', 40_000_000 + index)}",
            street: STREETS[(index / 5) % STREETS.size], street_number: (100 + index * 13).to_s,
            locality: locality, latitude: latitude, longitude: longitude,
            location_status: "confirmed", usual_driver: drivers[group],
            default_packages_count: 2 + index % 5,
            notes: index % 11 == 0 ? "Coordinar descarga con el encargado" : nil
          )
          schedule = if index < 100
            company.customer_schedules.create!(customer: customer, weekday: today.cwday,
              interval_weeks: index % 7 == 0 ? 2 : 1, starts_on: today)
          end
          position = index / 5 + 1
          status = stop_status(group, position)
          stop = company.stops.create!(
            scheduled_date: today, delivery_route: routes[group], customer: customer,
            customer_schedule: schedule, position: position, status: status,
            remito_number: "DEMO-#{today.strftime('%Y%m%d')}-#{format('%03d', index + 1)}",
            merchandise_summary: GOODS[index % GOODS.size], packages_count: 2 + index % 5,
            amount_to_collect: 3500 + index * 90,
            collected_amount: status == "delivered" ? 3500 + index * 90 : nil,
            payment_method: status == "delivered" ? (index.even? ? "cash" : "transfer") : nil,
            failure_reason: status == "not_delivered" ? failure_reason(position) : nil,
            driver_notes: status == "not_delivered" ? "Avisar a administración" : nil,
            completed_at: status == "pending" ? nil : Time.current,
            closed_by: status == "pending" ? nil : drivers[group]
          )
          create_incident!(company, admin, routes[group], stop, position) if group.zero? && status == "not_delivered"
        end

        multi_stop = routes[3].stops.order(:position).first
        multi_stop.update!(remito_number: nil)
        [ [ "R-DEMO-A", 2, 1800 ], [ "R-DEMO-B", multi_stop.packages_count - 2, multi_stop.amount_to_collect - 1800 ] ].each_with_index do |(remito, packages, amount), index|
          company.deliveries.create!(customer: multi_stop.customer, stop: multi_stop,
            scheduled_date: today, external_code: "DEMO-#{today.strftime('%Y%m%d')}-MULTI-#{index + 1}",
            remito_number: remito, packages_count: packages, amount_to_collect: amount)
        end

        routes.each_with_index do |route, index|
          route.recalculate_estimates!
          attrs = case index
          when 0 then { status: "in_progress", published_at: Time.current, started_at: Time.current }
          when 1, 2 then { status: "published", published_at: Time.current }
          when 4 then { status: "completed", published_at: Time.current, started_at: Time.current, completed_at: Time.current }
          else { status: "draft" }
          end
          route.update!(attrs)
        end

        create_import_preview!(company, admin, localities)
        company
      end
    end

    def self.reset!(company_id:, confirmation:)
      company = Company.find(company_id)
      unless company.demo? && company.name == NAME && confirmation == "REINICIAR DEMO #{company.id}"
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

    def self.create_incident!(company, admin, route, stop, position)
      cause_code = { "absent" => "absent", "closed" => "closed", "rejected" => "reject", "address_not_found" => "address" }.fetch(stop.failure_reason)
      cause = company.incident_causes.find_by!(code: cause_code, category: "visit")
      resolved = position == 13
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
