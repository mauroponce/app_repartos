module DriverSync
  class ReceiptResolution
    def self.payment_for(operation)
      return unless operation.action == "collect_payment"
      target = if operation.status == "applied"
        operation
      elsif operation.resolved_at? && %w[retry link].include?(operation.resolution_decision)
        operation.confirmed_operation
      end
      return unless target&.status == "applied" && target.action == "collect_payment" && target.user_id == operation.user_id
      original_customer = operation.customer_id || operation.payload["customer_id"]
      original_route = operation.delivery_route_id || operation.payload["delivery_route_id"]
      return if original_customer.blank? || original_route.blank?
      payment = target.company.water_payments.find_by(sync_operation: target, method: "transfer")
      return unless payment
      return if original_customer.present? && payment.customer_id.to_s != original_customer.to_s
      return if original_route.present? && payment.delivery_route_id.to_s != original_route.to_s
      payment
    end

    def self.attach_staged!(operation)
      payment = payment_for(operation)
      return unless payment
      operation.sync_operation_evidences.where(kind: "payment_receipt").order(:id).each do |evidence|
        next unless evidence.file.attached?
        payment.with_lock do
          payment.receipt.attach(evidence.file.blob) unless payment.receipt.attached?
        end
      end
    end
  end
end
