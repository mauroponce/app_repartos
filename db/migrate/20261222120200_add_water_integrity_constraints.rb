class AddWaterIntegrityConstraints < ActiveRecord::Migration[8.1]
  def change
    add_check_constraint :companies,
      "water_price_20l >= 0 AND water_price_12l >= 0 AND (NOT water_enabled OR (water_price_20l IS NOT NULL AND water_price_12l IS NOT NULL))",
      name: "companies_valid_water_prices"
    add_check_constraint :customers,
      "water_usual_20l >= 0 AND water_usual_12l >= 0 AND water_balance_20l >= 0 AND water_balance_12l >= 0",
      name: "customers_valid_water_quantities"
    add_check_constraint :stops,
      "water_planned_20l >= 0 AND water_planned_12l >= 0 AND water_delivered_20l >= 0 AND water_delivered_12l >= 0 AND water_returned_20l >= 0 AND water_returned_12l >= 0 AND water_delivered_20l <= water_planned_20l AND water_delivered_12l <= water_planned_12l AND (water_unit_price_20l IS NULL OR water_unit_price_20l >= 0) AND (water_unit_price_12l IS NULL OR water_unit_price_12l >= 0)",
      name: "stops_valid_water_quantities"
  end
end
