class AddIncidentPendingPackages < ActiveRecord::Migration[8.1]
  def change
    add_column :incidents, :pending_packages, :integer
    add_check_constraint :incidents, "pending_packages IS NULL OR pending_packages >= 0", name: "incidents_pending_packages_nonnegative"
  end
end
