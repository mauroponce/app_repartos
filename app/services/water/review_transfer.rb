module Water
  class ReviewTransfer
    class InvalidReview < StandardError; end

    def initialize(payment:, reviewer:, decision:, reason: nil)
      @payment, @reviewer, @decision, @reason = payment, reviewer, decision, reason
    end

    def call
      raise InvalidReview, "Sólo administración puede revisar transferencias." unless @reviewer.admin? && @reviewer.company_id == @payment.company_id
      raise InvalidReview, "Decisión inválida." unless %w[confirmed rejected].include?(@decision)
      raise InvalidReview, "Indicá el motivo del rechazo." if @decision == "rejected" && @reason.blank?

      changed = false
      @payment.customer.with_lock do
        @payment.lock!
        return @payment if @payment.status == @decision
        raise InvalidReview, "La transferencia ya fue revisada." unless @payment.method == "transfer" && @payment.status == "pending"

        changed = true
        @payment.update!(status: @decision, reviewed_by: @reviewer, reviewed_at: Time.current, review_reason: @reason)
        if @decision == "confirmed"
          @payment.create_account_entry!(
            company: @payment.company, customer: @payment.customer,
            stop: @payment.stop, actor: @reviewer,
            amount: -@payment.amount, kind: "payment"
          )
        end
        @payment
      end
      if changed && (@payment.delivery_route || @payment.stop&.delivery_route)
        DriverSync::BroadcastTrackingUpdate.after_commit(
          delivery_route: @payment.delivery_route || @payment.stop.delivery_route, stop: @payment.stop)
      end
      @payment
    end
  end
end
