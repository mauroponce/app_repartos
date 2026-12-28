module Water
  class CorrectProfileClosure
    class InvalidCorrection < StandardError; end

    def initialize(stop:, actor:, reason:, status:, delivered_20l:, delivered_12l:, returned_20l:, returned_12l:)
      @stop, @actor, @reason, @status = stop, actor, reason.to_s.strip, status
      @values = { delivered_20l: delivered_20l, delivered_12l: delivered_12l,
        returned_20l: returned_20l, returned_12l: returned_12l }
    end

    def call
      unless @stop.company.water_delivery? && @actor.admin? && @actor.company_id == @stop.company_id
        raise InvalidCorrection, "Sólo administración de esta empresa puede corregir la visita."
      end
      raise InvalidCorrection, "Indicá un motivo de al menos 10 caracteres." if @reason.length < 10
      raise InvalidCorrection, "Estado de corrección inválido." unless %w[delivered no_purchase].include?(@status)

      ActiveRecord::Base.transaction do
        @stop.lock!
        @stop.customer.lock!
        raise InvalidCorrection, "La visita no tiene un cierre confirmado." unless @stop.closed?
        if @stop.incidents.where.not(rescheduled_stop_id: nil).exists?
          raise InvalidCorrection, "La visita ya tiene un reintento vinculado; concilialo antes de corregir."
        end
        delivered = [ @values[:delivered_20l], @values[:delivered_12l] ].map { |raw| Integer(raw.to_s, 10) }
        if delivered.any?(&:negative?) || @status == "delivered" && delivered.sum.zero? || @status == "no_purchase" && delivered.sum.positive?
          raise InvalidCorrection, "El resultado no coincide con los bidones entregados."
        end

        before = @stop.attributes.slice("status", "water_delivered_20l", "water_delivered_12l", "water_returned_20l", "water_returned_12l")
        old_value = @stop.water_delivered_value
        Water::CorrectClosure.new(stop: @stop, actor: @actor, reason: @reason, status: @status,
          delivered_20l: @values[:delivered_20l], delivered_12l: @values[:delivered_12l],
          returned_20l: @values[:returned_20l], returned_12l: @values[:returned_12l]).call
        deltas = [ 20, 12 ].to_h do |size|
          type = @stop.company.returnable_container_types.find_by!(historical_key: "water_#{size}l")
          suffix = "#{size}l"
          previous = before.fetch("water_delivered_#{suffix}") - before.fetch("water_returned_#{suffix}")
          current = @stop.public_send("water_delivered_#{suffix}") - @stop.public_send("water_returned_#{suffix}")
          [ type.id, current - previous ]
        end
        ContainerBalances::ApplyCorrection.call(stop: @stop, actor: @actor, deltas: deltas, reason: @reason)
        @stop.update!(status: @status, failure_reason: nil)
        difference = @stop.water_delivered_value - old_value
        if difference != 0
          @stop.water_account_entries.create!(company: @stop.company, customer: @stop.customer,
            actor: @actor, kind: "adjustment", amount: difference, reason: @reason)
        end
        @stop.delivery_route&.record_event!(kind: "stop_corrected", actor: @actor,
          description: "Visita ##{@stop.id} corregida: #{@reason}",
          metadata: { stop_id: @stop.id, reason: @reason, before: before,
            after: @stop.attributes.slice(*before.keys), sale_difference: difference.to_s("F") })
      end
    rescue ArgumentError
      raise InvalidCorrection, "Indicá cantidades enteras de bidones."
    end
  end
end
