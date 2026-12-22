class AddWaterVisitOutcome < ActiveRecord::Migration[8.1]
  def change
    add_column :stops, :water_demand_confirmed, :boolean, default: false, null: false
    add_column :stops, :water_pending_20l_count, :integer, default: 0, null: false
    add_column :stops, :water_pending_12l_count, :integer, default: 0, null: false
    remove_check_constraint :stops, name: "stops_valid_status"
    add_check_constraint :stops,
      "status IN ('pending', 'delivered', 'no_purchase', 'partially_delivered', 'not_delivered', 'rescheduled', 'skipped')",
      name: "stops_valid_status"
    remove_check_constraint :stops, name: "stops_valid_water_quantities"
    add_check_constraint :stops,
      "water_planned_20l >= 0 AND water_planned_12l >= 0 AND " \
      "water_delivered_20l >= 0 AND water_delivered_12l >= 0 AND " \
      "water_returned_20l >= 0 AND water_returned_12l >= 0 AND " \
      "water_pending_20l_count >= 0 AND water_pending_12l_count >= 0 AND " \
      "(water_unit_price_20l IS NULL OR water_unit_price_20l >= 0) AND " \
      "(water_unit_price_12l IS NULL OR water_unit_price_12l >= 0)",
      name: "stops_valid_water_quantities"
  end
end
