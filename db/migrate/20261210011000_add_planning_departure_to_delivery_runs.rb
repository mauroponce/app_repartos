class AddPlanningDepartureToDeliveryRuns < ActiveRecord::Migration[8.0]
  def change
    add_column :delivery_runs, :planning_departure, :string
    add_check_constraint :delivery_runs, "planning_departure IS NULL OR planning_departure ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'", name: "run_planning_departure"
  end
end
