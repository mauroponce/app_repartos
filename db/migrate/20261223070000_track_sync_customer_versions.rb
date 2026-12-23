class TrackSyncCustomerVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :sync_operations, :customer_version_from, :datetime, precision: 6
    add_column :sync_operations, :customer_version_to, :datetime, precision: 6
    add_index :sync_operations, [ :company_id, :user_id, :customer_version_from, :customer_version_to ],
      name: "index_sync_operations_customer_version_chain"
  end
end
