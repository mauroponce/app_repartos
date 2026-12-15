module AdminV2Helper
  V2_MODULES = [
    [ "Programar", "CalendarDays", [ [ :clients, "Clientes", "Store" ], [ :agenda, "Entregas y visitas", "CalendarClock" ], [ :products, "Productos", "Package" ] ] ],
    [ "Organizar", "Route", [ [ :plan, "Planificar rutas", "Route" ], [ :assign, "Asignaciones", "CalendarCheck" ], [ :vehicles, "Vehículos", "Truck" ], [ :people, "Conductores", "Users" ], [ :weekly, "Rutas semanales", "Repeat2" ] ] ],
    [ "Seguir", "MapPin", [ [ :follow, "Seguimiento", "MapPin" ], [ :issues, "Incidencias", "CircleAlert" ], [ :causes, "Causas", "ListChecks" ], [ :sheets, "Hojas de ruta", "ClipboardList" ] ] ],
    [ "Analizar", "Chart", [ [ :report, "Resumen del día", "Chart" ], [ :usage, "Uso de la flota", "Truck" ] ] ]
  ].freeze
  V2_SETTINGS_MODULE = [ "Empresa", nil, [ [ :clients, "Clientes", "Store" ], [ :vehicles, "Vehículos", "Truck" ], [ :people, "Conductores", "Users" ] ] ].freeze
  V2_COUNTRIES = {
    "ar" => "Argentina", "bo" => "Bolivia", "br" => "Brasil", "cl" => "Chile", "co" => "Colombia",
    "cr" => "Costa Rica", "ec" => "Ecuador", "sv" => "El Salvador", "gt" => "Guatemala", "hn" => "Honduras",
    "mx" => "México", "ni" => "Nicaragua", "pa" => "Panamá", "py" => "Paraguay", "pe" => "Perú",
    "do" => "República Dominicana", "uy" => "Uruguay", "ve" => "Venezuela", "" => "Todos los países"
  }.freeze

  def v2_path(page, date: @date)
    path = case page.to_sym
    when :clients then customers_path
    when :agenda then admin_agenda_path
    when :products then products_path
    when :plan then daily_planning_path
    when :assign then admin_assignments_path
    when :vehicles then vehicles_path
    when :people then drivers_path
    when :weekly then admin_weekly_routes_path
    when :follow then operations_path
    when :issues then incidents_path
    when :causes then incident_causes_path
    when :sheets then admin_sheets_path
    when :report then admin_daily_report_path
    when :usage then admin_fleet_usage_path
    when :settings then edit_company_settings_path
    end
    return path unless date && page.to_sym.in?(%i[agenda plan assign vehicles people follow sheets report usage])
    "#{path}?#{ { date: date.iso8601 }.to_query }"
  end

  def v2_icon(name, size = 18)
    tag.svg(class: "ic", width: size, height: size, aria: { hidden: true }) { tag.use(href: "#ic-#{name}") }
  end

  def v2_current_module
    V2_MODULES.find { |(_, _, pages)| pages.any? { |item| item.first == @v2_page } }
  end

  def v2_sidebar_module
    v2_current_module || V2_SETTINGS_MODULE
  end

  def v2_title
    V2_MODULES.flat_map(&:last).find { |item| item.first == @v2_page }&.second || "Configuración"
  end

  def v2_count(number, singular, plural = "#{singular}s")
    "#{number} #{number == 1 ? singular : plural}"
  end

  def v2_pill(label, style = nil)
    tag.span(label, class: [ "pill", style ])
  end

  # The native select paints its chosen option differently when Rails inserts
  # whitespace text nodes between options. Keep the approved control's markup.
  def v2_country_options(selected)
    safe_join(V2_COUNTRIES.map do |code, name|
      %(<option value="#{ERB::Util.html_escape(code)}" #{code == selected ? 'selected' : ''}>#{ERB::Util.html_escape(name)}</option>).html_safe
    end)
  end

  def v2_driver_name(driver)
    return tag.span("Sin asignar", class: "dim") unless driver
    initials = driver.name.split.first(2).map { |part| part[0] }.join.upcase
    tag.span(class: "whoName") do
      tag.span(initials, class: "face", style: "--clr:#{driver.display_color || '#3166d2'}") + tag.span { tag.b(driver.name) }
    end
  end

  def v2_vehicle_title(vehicle)
    tag.div(class: "row vtitle") do
      render("vehicles/v2_truck", vehicle: vehicle) + tag.div(tag.b(vehicle.name) + tag.small(Vehicle::KINDS.fetch(vehicle.kind)))
    end
  end

  def v2_identity(driver)
    tag.span(class: "whoName") do
      tag.i(class: "dotWho", style: "--clr:#{driver.display_color || '#2362d4'};--sz:10px") + driver.name
    end
  end

  def v2_vehicle_state(vehicle)
    return "Inactivo" if vehicle.inactive?
    return "En taller" if vehicle.shop?
    return "No disponible" if @unavailable_vehicle_ids.include?(vehicle.id)
    return "Con ruta" if @routes_by_vehicle.key?(vehicle.id)
    "Disponible"
  end

  def v2_open_incident_count
    @v2_open_incident_count ||= Current.company.incidents.unresolved.count
  end

  def v2_sample_ready?
    kangoo = @vehicles&.find { |vehicle| vehicle.name == "Renault Kangoo" }
    camila = @drivers&.find { |driver| driver.name == "Camila Acosta" }
    Current.user.email_address == DemoV2Seeds::ADMIN_EMAIL && @date == DemoV2Seeds::DATE &&
      Current.company.vehicles_enabled? && Current.company.capacity_control_enabled? &&
      kangoo&.active? && kangoo.package_capacity == 80 && camila&.active? &&
      camila.driver_work_periods.any? { |period| period.weekday == @date.cwday } &&
      @projection.routes.empty? && @projection.unassigned.size == 12 &&
      @projection.unassigned.sum { |item| item.package_count.to_i } == 120
  end

  def v2_time_label(item)
    case item.time_preference
    when "morning" then "Mañana"
    when "afternoon" then "Tarde"
    when "preferred" then "Pref. #{item.preferred_time&.strftime('%H:%M')}"
    when "window" then "#{item.window_start&.strftime('%H:%M')}–#{item.window_end&.strftime('%H:%M')}"
    else "Sin horario"
    end
  end

  def v2_driver_shift_label(driver, date)
    period = driver.driver_work_periods.find { |item| item.weekday == date.cwday }
    return "Franco" unless period
    format = ->(minutes) { "%02d:%02d" % minutes.divmod(60) }
    "#{format.call(period.starts_at_minute)}–#{format.call(period.ends_at_minute)}"
  end
end
