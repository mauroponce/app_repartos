# Recomputes only the two published, synthetic pilot routes using the configured
# private OSRM service. The route order and confirmed visits remain untouched.
class DemoPilotRoutes
  def self.call(company:, client: Osrm::Client.new)
    raise "Solo disponible en desarrollo o test" unless Rails.env.development? || Rails.env.test?
    raise "La empresa no es el escenario demo" unless company.users.exists?(email_address: DemoPilotSeeds::ADMIN_EMAIL)

    runs = company.delivery_runs.where(generation_key: %w[pilot:v1:published:1 pilot:v1:published:2]).order(:id).to_a
    raise "Faltan las dos hojas publicadas del escenario demo" unless runs.size == 2 && runs.all? { |run| run.status.in?(%w[assigned in_progress completed]) }
    identity = RouteOptimization::Dataset.identity
    raise "El mapa OSRM no tiene versión verificable" unless identity
    results = runs.filter_map do |run|
      next if run.manual_route_calculation&.current_for?(run)
      fingerprint = RouteGeometryFingerprint.for(run)
      [ run, fingerprint, ManualRouteCalculator.call(run: run, client: client, allow_executed: true) ]
    end
    company.with_lock do
      results.each do |run, fingerprint, result|
        run.reload
        unless run.status.in?(%w[assigned in_progress completed]) && RouteGeometryFingerprint.for(run) == fingerprint && RouteOptimization::Dataset.identity == identity
          raise "La hoja o el mapa demo cambió durante el cálculo; reintentá"
        end
        calculation = company.manual_route_calculations.find_or_initialize_by(delivery_run: run)
        calculation.update!(fingerprint: fingerprint, dataset_identity: identity,
          state: "ready", result: result, error_message: nil)
      end
    end
    results.size
  end
end
