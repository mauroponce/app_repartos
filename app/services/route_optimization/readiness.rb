module RouteOptimization
  class Readiness
    attr_reader :state, :message, :finish

    def current?
      @current == true
    end

    def initialize(run:, proposal: nil)
      @state = "No evaluable"
      @message = "No hay una estimación vial vigente. Revisá las ventanas y la jornada antes de publicar manualmente."
      @finish = nil
      return unless proposal && proposal.status == "ready" && proposal.expires_at > Time.current
      return unless proposal.delivery_run_id == run.id
      unless proposal.result["dataset_identity"].blank? || proposal.result["dataset_identity"] == Dataset.identity
        @message = "El mapa cambió; la propuesta quedó desactualizada. Solicitá un nuevo cálculo."
        return
      end
      unless Problem.new(run, settings: proposal.settings).fingerprint == proposal.fingerprint
        @message = "La propuesta quedó desactualizada por cambios en la hoja. Solicitá un nuevo cálculo."
        return
      end
      @current = true

      metrics = proposal.result.dig("proposed")
      return unless metrics && metrics["finish"].is_a?(Numeric)
      unless metrics["feasible"]
        @state = "Riesgo por ventana/jornada"
        @message = "La propuesta incumple ventanas o conexiones viales; sus métricas pueden ser parciales."
        return
      end
      @finish = metrics["finish"]
      workday = run.company.routing_workday_minutes
      unless workday
        @message = "No se configuró una jornada máxima. Hay tiempos viales, pero no se puede evaluar la finalización contra la jornada."
        return
      end
      over_workday = metrics["finish"] > metrics["departure"].to_f + workday * 60
      if over_workday
        @state = "Riesgo por ventana/jornada"
        @message = "La finalización estimada supera la jornada configurada."
      else
        @state = "Viable estimada"
        @message = "Cumple las ventanas y la jornada configurada según OSRM. No incluye tránsito en vivo."
      end
    rescue ArgumentError, Osrm::Client::Error
      @state = "No evaluable"
      @message = "La propuesta quedó desactualizada. Solicitá un nuevo cálculo."
    end
  end
end
