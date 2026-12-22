module NavigationHelper
  def admin_nav_modules
    [
      {
        key: :plan,
        label: "Planificar",
        icon: "Route",
        path: admin_planning_path,
        controllers: %w[planning recurring delivery_routes stops],
        items: [
          { label: "Rutas del día", path: admin_planning_path, icon: "Route", controllers: %w[planning delivery_routes stops] },
          { label: "Recurrentes", path: admin_recurring_path, icon: "Calendar", controllers: %w[recurring] }
        ]
      },
      {
        key: :track,
        label: "Seguimiento",
        icon: "MapPin",
        path: admin_tracking_path,
        controllers: %w[tracking incidents incident_causes history],
        items: [
          { label: "En vivo", path: admin_tracking_path, icon: "Radio", controllers: %w[tracking] },
          {
            label: "Incidencias",
            path: admin_incidents_path,
            icon: "CircleAlert",
            controllers: %w[incidents],
            badge_count: open_incidents_nav_badge[:count],
            badge_tone: open_incidents_nav_badge[:tone]
          },
          { label: "Causas", path: admin_incident_causes_path, icon: "ListChecks", controllers: %w[incident_causes] },
          { label: "Historial", path: admin_history_path, icon: "History", controllers: %w[history] }
        ]
      },
      {
        key: :fleet,
        label: "Flota y Clientes",
        icon: "Truck",
        path: admin_customers_path,
        controllers: %w[customers customer_imports water_accounts drivers driver_absences vehicles],
        items: [
          { label: "Clientes", path: admin_customers_path, icon: "Store", controllers: %w[customers customer_imports] },
          *(current_company&.water_delivery? ? [ { label: "Cobranzas", path: admin_water_accounts_path, icon: "HandCoins", controllers: %w[water_accounts] } ] : []),
          { label: "Repartidores", path: admin_drivers_path, icon: "Users", controllers: %w[drivers driver_absences] },
          { label: "Vehículos", path: admin_vehicles_path, icon: "Truck", controllers: %w[vehicles] }
        ]
      },
      {
        key: :settings,
        label: "Configuración",
        icon: "Settings",
        path: admin_settings_path,
        controllers: %w[settings],
        items: []
      },
      {
        key: :analyze,
        label: "Analizar",
        disabled: true,
        badge: "Próximamente",
        controllers: [],
        items: []
      }
    ]
  end

  def active_nav_module
    return :super_admin if current_user&.super_admin?

    found = admin_nav_modules.find { |m| !m[:disabled] && m[:controllers].include?(controller_name) }
    found ? found[:key] : :plan
  end

  def active_nav_items
    mod = admin_nav_modules.find { |m| m[:key] == active_nav_module }
    mod ? mod[:items] : []
  end

  def open_incidents_nav_badge
    return @open_incidents_nav_badge if defined?(@open_incidents_nav_badge)
    return @open_incidents_nav_badge = { count: 0, tone: :blue } unless current_company

    rows = current_company.incidents.active_cases.pluck(:urgent)
    @open_incidents_nav_badge = {
      count: rows.size,
      tone: rows.include?(true) ? :danger : :blue
    }
  end
end
