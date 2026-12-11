class CreateDeliveryRunDriverChanges < ActiveRecord::Migration[8.1]
  def change
    create_table :delivery_run_driver_changes do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_run, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.bigint :from_driver_id
      t.bigint :to_driver_id, null: false
      t.integer :assignment_version, null: false
      t.string :reason, null: false, limit: 500
      t.timestamps
    end
    add_foreign_key :delivery_run_driver_changes, :users, column: :from_driver_id
    add_foreign_key :delivery_run_driver_changes, :users, column: :to_driver_id
    add_index :delivery_run_driver_changes, [ :delivery_run_id, :assignment_version ], unique: true, name: "index_driver_changes_on_run_and_version"
  end
end
