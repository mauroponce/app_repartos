module NavigationHelper
  def admin_nav_modules
    [
      {
        key: :plan,
        label: "Repartos",
        icon: "Route",
        path: admin_planning_path,
        controllers: %w[planning delivery_routes stops tracking incidents history route_reconciliations]
      },
      {
        key: :fleet,
        label: "Clientes",
        icon: "Store",
        path: admin_customers_path,
        controllers: %w[customers customer_imports water_accounts]
      },
      {
        key: :drivers,
        label: "Repartidores",
        icon: "Users",
        path: admin_drivers_path,
        controllers: %w[drivers driver_absences vehicles]
      },
      {
        key: :products,
        label: "Productos",
        icon: "Package",
        path: admin_products_path,
        disabled: !current_company&.water_delivery?,
        controllers: %w[products returnable_container_types]
      },
      {
        key: :analyze,
        label: "Analizar",
        icon: "ChartColumn",
        path: admin_intelligent_reports_path,
        controllers: %w[commercial_opportunities intelligent_reports]
      }
    ]
  end

  def active_nav_module
    return :super_admin if current_user&.super_admin?
    return nil if controller_name == "profiles"

    found = admin_nav_modules.find { |m| !m[:disabled] && m[:controllers].include?(controller_name) }
    found ? found[:key] : :plan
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
