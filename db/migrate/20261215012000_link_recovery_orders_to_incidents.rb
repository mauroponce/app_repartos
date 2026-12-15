class LinkRecoveryOrdersToIncidents < ActiveRecord::Migration[8.1]
  def change
    add_reference :delivery_orders, :recovery_incident
    add_foreign_key :delivery_orders, :incidents, column: [ :company_id, :recovery_incident_id ], primary_key: [ :company_id, :id ], name: "delivery_orders_tenant_recovery_incident"
    add_index :delivery_orders, [ :company_id, :recovery_incident_id ], where: "recovery_incident_id IS NOT NULL", name: "delivery_orders_recovery_incident"
  end
end
