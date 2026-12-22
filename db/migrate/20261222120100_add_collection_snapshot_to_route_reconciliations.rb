class AddCollectionSnapshotToRouteReconciliations < ActiveRecord::Migration[8.1]
  def change
    add_column :route_reconciliations, :collections_snapshot, :jsonb, default: {}, null: false
  end
end
