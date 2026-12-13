class ManualRouteCalculation < ApplicationRecord
  include TenantIntegrity
  belongs_to :delivery_run
  validates :state, inclusion: { in: %w[queued processing ready failed] }
  validates :fingerprint, presence: true
  validate -> { same_company(:delivery_run) }
  after_commit :notify_change

  def current_for?(run)
    state == "ready" && inputs_current_for?(run)
  end

  def inputs_current_for?(run)
    delivery_run_id == run.id && dataset_identity == RouteOptimization::Dataset.identity && RouteGeometryFingerprint.matches?(run, fingerprint)
  end

  def risk_message_for(run)
    return "No calculado" unless current_for?(run)
    return "Riesgo por ventana o jornada" if result.fetch("window_risk_ids", []).any? || workday_risk_for?(run)
    return "Jornada máxima no configurada; ventanas sin conflicto detectado" unless run.company.routing_workday_minutes
    "Sin conflicto horario detectado"
  end

  def workday_risk_for?(run)
    limit = run.company.routing_workday_minutes
    departure, finish = result.values_at("departure", "finish")
    return nil unless limit && departure.is_a?(Numeric) && finish.is_a?(Numeric)
    finish > departure + limit * 60
  end

  def self.request!(user:, run:, expected_revision: nil)
    enqueue = false
    calculation = nil
    user.company.with_lock do
      user.reload
      raise ArgumentError, "No tenés permiso para calcular esta hoja" unless user.active? && user.manages_customers? && user.company_id == run.company_id
      run = user.company.delivery_runs.find(run.id)
      raise ArgumentError, "La hoja cambió; revisá y solicitá otro cálculo" if expected_revision && run.updated_at.iso8601(6) != expected_revision
      raise ArgumentError, "La hoja no admite cambios" unless run.editable?
      RouteOptimization::Problem.new(run)
      fingerprint = RouteGeometryFingerprint.for(run)
      identity = RouteOptimization::Dataset.identity
      calculation = find_or_initialize_by(company: user.company, delivery_run: run)
      unless calculation.persisted? && calculation.fingerprint == fingerprint && calculation.dataset_identity == identity && calculation.state.in?(%w[queued processing ready])
        calculation.update!(fingerprint: fingerprint, dataset_identity: identity, state: "queued", result: {}, error_message: nil)
        enqueue = true
      end
    end
    CalculateManualRouteJob.perform_later(user.company_id, run.id, calculation.fingerprint) if enqueue
    calculation
  end

  private

  def notify_change
    Turbo::StreamsChannel.broadcast_action_to(company, :operations, action: "operations_refresh")
  rescue StandardError => error
    Rails.logger.warn("Manual route notification unavailable: #{error.class.name}")
  end
end
