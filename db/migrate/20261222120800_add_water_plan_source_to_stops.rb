class AddWaterPlanSourceToStops < ActiveRecord::Migration[8.1]
  def change
    add_column :stops, :water_plan_source, :string, default: "manual", null: false
    add_check_constraint :stops, "water_plan_source IN ('manual', 'automatic')", name: "stops_valid_water_plan_source"
  end
end
