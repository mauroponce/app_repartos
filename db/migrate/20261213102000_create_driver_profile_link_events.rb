class CreateDriverProfileLinkEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :driver_profile_link_events do |t|
      t.references :company, null: false, foreign_key: true
      t.references :driver_profile, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.datetime :created_at, null: false
    end
    add_index :driver_profile_link_events, [ :company_id, :driver_profile_id ], unique: true,
      name: "driver_profile_link_events_profile_once"
    add_foreign_key :driver_profile_link_events, :driver_profiles, column: [ :company_id, :driver_profile_id ],
      primary_key: [ :company_id, :id ], name: "driver_profile_link_events_profile_tenant"
    add_foreign_key :driver_profile_link_events, :users, column: [ :company_id, :user_id ],
      primary_key: [ :company_id, :id ], name: "driver_profile_link_events_user_tenant"
    add_foreign_key :driver_profile_link_events, :users, column: [ :company_id, :actor_id ],
      primary_key: [ :company_id, :id ], name: "driver_profile_link_events_actor_tenant"
  end
end
