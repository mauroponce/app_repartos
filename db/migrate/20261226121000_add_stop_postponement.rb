class AddStopPostponement < ActiveRecord::Migration[8.1]
  def change
    add_column :stops, :postponed_at, :datetime
    add_column :stops, :postponement_reason, :text
    add_column :stops, :postponement_time, :time
    add_column :stops, :postponement_count, :integer, default: 0, null: false
    add_check_constraint :stops, "postponement_count >= 0", name: "stops_nonnegative_postponement_count"
  end
end
