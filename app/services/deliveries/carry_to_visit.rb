module Deliveries
  class CarryToVisit
    def initialize(source_stop:, target_stop:)
      @source_stop = source_stop
      @target_stop = target_stop
    end

    def call
      deliveries = @source_stop.deliveries.lock.order(:id).to_a
      return 0 if deliveries.empty? && @source_stop.delivery_attempts.none?

      unless %w[not_delivered rescheduled].include?(@source_stop.status) &&
          @target_stop.status == "pending" &&
          @target_stop.company_id == @source_stop.company_id &&
          @target_stop.customer_id == @source_stop.customer_id &&
          @target_stop.scheduled_date >= @source_stop.scheduled_date &&
          deliveries.any? && deliveries.none? { |delivery| delivery.attempted_stops.where(status: %w[delivered partially_delivered]).exists? }
        @source_stop.errors.add(:base, "Las entregas de esta visita requieren conciliación antes de reprogramarse.")
        raise ActiveRecord::RecordInvalid.new(@source_stop)
      end

      deliveries.each { |delivery| delivery.update!(stop: @target_stop) }
      deliveries.size
    end
  end
end
