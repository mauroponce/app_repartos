class CalculateManualRouteJob < ApplicationJob
  self.enqueue_after_transaction_commit = true
  queue_as :default

  def perform(company_id, run_id, fingerprint)
    company = Company.find_by(id: company_id)
    return unless company
    calculation = company.manual_route_calculations.find_by(delivery_run_id: run_id, fingerprint: fingerprint, state: %w[queued processing])
    return unless calculation
    run = company.delivery_runs.find(run_id)
    unless calculation.inputs_current_for?(run)
      calculation.update!(state: "failed", error_message: "La hoja o el mapa cambió; solicitá otro cálculo")
      return
    end
    calculation.update!(state: "processing")
    result = ManualRouteCalculator.call(run: run)
    company.with_lock do
      current = company.manual_route_calculations.find_by(delivery_run_id: run_id, fingerprint: fingerprint)
      next unless current
      if current.inputs_current_for?(run.reload)
        current.update!(state: "ready", result: result, error_message: nil)
      else
        current.update!(state: "failed", error_message: "La hoja o el mapa cambió durante el cálculo")
      end
    end
  rescue Osrm::Client::Error, ArgumentError, ActiveRecord::RecordInvalid => error
    company&.manual_route_calculations&.find_by(delivery_run_id: run_id, fingerprint: fingerprint)&.update!(state: "failed", error_message: error.message.first(1000))
  end
end
