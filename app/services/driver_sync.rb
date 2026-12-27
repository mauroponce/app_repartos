module DriverSync
  def self.resolve_customer(company:, user:, payload:)
    if payload["customer_creation_operation_id"].present?
      created = company.sync_operations.find_by(operation_id: payload["customer_creation_operation_id"],
        user: user, action: "create_customer")
      return created.customer if created&.status == "applied"
      if created&.resolved_at? && %w[link_customer retry link].include?(created.resolution_decision)
        return created.customer || created.confirmed_operation&.customer
      end
      return nil
    end
    company.customers.active.find_by(id: payload["customer_id"])
  end
end
