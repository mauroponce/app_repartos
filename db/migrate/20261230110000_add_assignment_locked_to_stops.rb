class AddAssignmentLockedToStops < ActiveRecord::Migration[8.1]
  def change
    add_column :stops, :assignment_locked, :boolean, default: false, null: false
  end
end
