module Deliveries
  class CarryToVisit
    def initialize(source_stop:, target_stop:, delivery_ids: nil)
      @source_stop = source_stop
      @target_stop = target_stop
      @delivery_ids = delivery_ids
    end

    def call
      deliveries = @source_stop.deliveries.lock.order(:id).to_a
      return 0 if deliveries.empty? && @source_stop.delivery_attempts.none?

      selected = @delivery_ids ? deliveries.select { |delivery| @delivery_ids.include?(delivery.id) } : deliveries
      if @delivery_ids && (selected.size != @delivery_ids.size || selected.empty?)
        @source_stop.errors.add(:base, "Seleccioná remitos vigentes de esta visita para el reintento.")
        raise ActiveRecord::RecordInvalid.new(@source_stop)
      end

      unless %w[not_delivered rescheduled partially_delivered].include?(@source_stop.status) &&
          @target_stop.status == "pending" &&
          @target_stop.company_id == @source_stop.company_id &&
          @target_stop.customer_id == @source_stop.customer_id &&
          @target_stop.scheduled_date >= @source_stop.scheduled_date &&
          selected.any? && selected.none? { |delivery| delivery.attempted_stops.where(status: "delivered").exists? } &&
          (@source_stop.status != "partially_delivered" || @delivery_ids.present?)
        @source_stop.errors.add(:base, "Las entregas de esta visita requieren conciliación antes de reprogramarse.")
        raise ActiveRecord::RecordInvalid.new(@source_stop)
      end

      selected.each { |delivery| delivery.update!(stop: @target_stop) }
      selected.size
    end
  end
end
