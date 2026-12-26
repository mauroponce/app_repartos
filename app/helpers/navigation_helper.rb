module NavigationHelper
  def admin_nav_modules
    [
      {
        key: :plan,
        label: "Repartos",
        icon: "Route",
        path: admin_planning_path,
        controllers: %w[planning delivery_routes stops tracking incidents history route_reconciliations],
        items: [
          { label: "Repartos", path: admin_planning_path, icon: "Route", controllers: %w[planning tracking delivery_routes stops route_reconciliations] },
          {
            label: "Incidencias",
            path: admin_incidents_path,
            icon: "CircleAlert",
            controllers: %w[incidents],
            badge_count: open_incidents_nav_badge[:count],
            badge_tone: open_incidents_nav_badge[:tone]
          }
        ]
      },
      {
        key: :fleet,
        label: "Clientes",
        icon: "Truck",
        path: admin_customers_path,
        controllers: %w[customers customer_imports water_accounts],
        items: [
          { label: "Clientes", path: admin_customers_path, icon: "Store", controllers: %w[customers customer_imports] },
          *(current_company&.water_delivery? ? [ { label: "Cobranzas", path: admin_water_accounts_path, icon: "Wallet", controllers: %w[water_accounts] } ] : [])
        ]
      },
      {
        key: :settings,
        label: "Configuración",
        icon: "Settings",
        path: admin_settings_path,
        controllers: %w[settings drivers driver_absences vehicles products returnable_container_types],
        items: [
          { label: "Configuración", path: admin_settings_path, icon: "Settings", controllers: %w[settings] },
          *(current_company&.water_delivery? ? [ { label: "Productos y precios", path: admin_products_path, icon: "Package", controllers: %w[products returnable_container_types] } ] : []),
          { label: "Repartidores", path: admin_drivers_path, icon: "Users", controllers: %w[drivers driver_absences] },
          { label: "Vehículos", path: admin_vehicles_path, icon: "Truck", controllers: %w[vehicles] }
        ]
      },
      {
        key: :analyze,
        label: "Analizar",
        path: admin_intelligent_reports_path,
        disabled: !current_company&.water_delivery?,
        badge: current_company&.water_delivery? ? nil : "Próximamente",
        controllers: %w[commercial_opportunities intelligent_reports],
        items: current_company&.water_delivery? ? [
          { label: "Informe inteligente", path: admin_intelligent_reports_path, icon: "ChartColumn", controllers: %w[intelligent_reports] },
          { label: "Oportunidades", path: admin_commercial_opportunities_path, icon: "Lightbulb", controllers: %w[commercial_opportunities] }
        ] : []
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

    @open_incidents_nav_badge = {
      count: current_company.incidents.active_cases.count,
      tone: :blue
    }
  end
end
