class CreateLoginThrottles < ActiveRecord::Migration[8.1]
  def change
    create_table :login_throttles do |t|
      t.string :key_digest, null: false
      t.integer :failed_count, default: 0, null: false
      t.datetime :blocked_until
      t.datetime :last_attempt_at
      t.timestamps
    end
    add_index :login_throttles, :key_digest, unique: true
  end
end
