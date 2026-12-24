class AddWaterScheduleSnapshotToStops < ActiveRecord::Migration[8.1]
  def change
    add_reference :stops, :water_usual_driver, foreign_key: { to_table: :users, on_delete: :nullify }
    add_column :stops, :water_usual_order, :integer
    add_column :stops, :water_schedule_snapshot, :boolean, null: false, default: false
    add_check_constraint :stops, "water_usual_order IS NULL OR water_usual_order > 0", name: "stops_water_usual_order_positive"
  end
end
