class RetireScheduleWeekdays < ActiveRecord::Migration[8.1]
  def change
    add_column :delivery_schedules, :retired, :boolean, default: false, null: false
    add_column :delivery_schedules, :finished_at, :datetime
  end
end
