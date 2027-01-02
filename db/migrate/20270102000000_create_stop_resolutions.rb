class CreateStopResolutions < ActiveRecord::Migration[8.1]
  def change
    create_table :stop_resolutions do |t|
      t.references :company, null: false, foreign_key: true
      t.references :original_stop, null: false, foreign_key: { to_table: :stops }, index: { unique: true }
      t.references :target_stop, foreign_key: { to_table: :stops }
      t.references :resolved_by, null: false, foreign_key: { to_table: :users }
      t.string :kind, null: false
      t.text :reason
      t.datetime :resolved_at, null: false
      t.timestamps
    end
    add_check_constraint :stop_resolutions,
      "(kind = 'rescheduled' AND target_stop_id IS NOT NULL) OR (kind = 'skipped' AND target_stop_id IS NULL)",
      name: "stop_resolutions_valid_kind_target"
  end
end
