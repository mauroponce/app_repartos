module DriverSync
  def self.resolve_customer(company:, user:, payload:)
    if payload["customer_creation_operation_id"].present?
      created = company.sync_operations.find_by(operation_id: payload["customer_creation_operation_id"],
        user: user, action: "create_customer", status: "applied")
      return created&.customer
    end
    company.customers.active.find_by(id: payload["customer_id"])
  end
end
