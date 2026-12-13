class DriverRouteWork
  attr_reader :driver, :date, :runs, :suggested, :unlinked, :unassigned, :other_driver

  def initialize(snapshot:, driver:)
    @driver, @date = driver, snapshot.date
    @runs = snapshot.runs.select { |run| run.driver_id == driver.id }
    free = snapshot.orders.select { |order| order.pending? && order.visit_id.nil? }
    @suggested, @unlinked, @unassigned, @other_driver = [], [], [], []
    free.each do |order|
      profile = order.driver_profile
      if profile.nil?
        @unassigned << order
      elsif profile.user_id.nil? || profile.user&.company_id != snapshot.company.id
        @unlinked << order
      elsif profile.user_id == driver.id
        @suggested << order
      else
        @other_driver << order
      end
    end
  end

  def draft_runs
    runs.select(&:draft?)
  end

  def stop_count(run:, orders:)
    existing = run ? run.visits.size : 0
    keys = run ? run.visits.filter_map { |visit| visit.delivery_orders.first&.planning_key }.to_set : Set.new
    new_keys = orders.map(&:planning_key).uniq.reject { |key| keys.include?(key) }
    existing + new_keys.size
  end

  def counts(orders)
    { deliveries: orders.count(&:delivery_kind?), visits: orders.count(&:visit_kind?) }
  end

  def location_issue(order)
    customer = order.customer
    return "Falta marcar el punto. Podés revisar el orden manual sin kilómetros ni horarios calculados" unless customer.routing_location?
    current_address = [ customer.address, customer.city ].compact.join(", ")
    return "La dirección del pedido es distinta. Pedido: #{order.customer_address}. Cliente: #{current_address}. Revisá el pedido o seguí en orden manual" unless order.customer_address == current_address

    bounds = coverage_bounds
    if bounds && !customer.longitude.to_f.between?(bounds[0], bounds[2]) || bounds && !customer.latitude.to_f.between?(bounds[1], bounds[3])
      "Fuera de cobertura vial. Podés revisar el orden manual"
    end
  rescue Osrm::Client::Error => error
    error.message
  end

  private

  def coverage_bounds
    @coverage_bounds = RouteOptimization::Dataset.coverage unless defined?(@coverage_bounds)
    @coverage_bounds
  end
end
