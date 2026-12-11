class CreateRecurringPreparationRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :recurring_preparation_requests do |t|
      t.references :company, null: false, foreign_key: true
      t.date :scheduled_date, null: false
      t.uuid :token, null: false
      t.datetime :enqueued_at, null: false
      t.datetime :completed_at
      t.timestamps
    end

    add_index :recurring_preparation_requests, [ :company_id, :scheduled_date ], unique: true,
      name: "recurring_preparation_company_date"
  end
end
