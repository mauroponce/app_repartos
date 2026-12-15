class TrackDriverWorkScheduleConfiguration < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :work_schedule_configured, :boolean, null: false, default: false
  end
end
