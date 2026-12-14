class CreateWeeklyRouteTemplates < ActiveRecord::Migration[8.1]
  def change
    create_table :weekly_route_templates do |t|
      t.bigint :company_id, null: false
      t.uuid :series_key, null: false
      t.integer :weekday, null: false
      t.date :effective_from, null: false
      t.date :effective_until
      t.bigint :driver_id
      t.bigint :vehicle_id
      t.string :name, null: false
      t.string :planning_departure, null: false
      t.string :routing_origin, null: false
      t.boolean :routing_return_to_depot, null: false, default: false
      t.timestamps
    end
    add_index :weekly_route_templates, [ :company_id, :series_key, :effective_from ], unique: true, name: "weekly_route_versions_unique"
    add_index :weekly_route_templates, [ :company_id, :weekday, :effective_from ], name: "weekly_routes_for_date"
    add_index :weekly_route_templates, [ :company_id, :id ], unique: true
    add_check_constraint :weekly_route_templates, "weekday BETWEEN 1 AND 7", name: "weekly_route_weekday"
    add_check_constraint :weekly_route_templates, "effective_until IS NULL OR effective_until >= effective_from", name: "weekly_route_dates"
    add_check_constraint :weekly_route_templates, "routing_origin IN ('company', 'open')", name: "weekly_route_origin"
    add_check_constraint :weekly_route_templates, "planning_departure ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'", name: "weekly_route_departure"
    add_foreign_key :weekly_route_templates, :companies
    add_foreign_key :weekly_route_templates, :users, column: [ :company_id, :driver_id ], primary_key: [ :company_id, :id ]
    add_foreign_key :weekly_route_templates, :vehicles, column: [ :company_id, :vehicle_id ], primary_key: [ :company_id, :id ]

    create_table :weekly_route_members do |t|
      t.bigint :company_id, null: false
      t.bigint :weekly_route_template_id, null: false
      t.bigint :delivery_schedule_id, null: false
      t.integer :position, null: false
      t.timestamps
    end
    add_index :weekly_route_members, [ :company_id, :weekly_route_template_id, :delivery_schedule_id ], unique: true, name: "weekly_route_member_unique"
    add_index :weekly_route_members, [ :company_id, :weekly_route_template_id, :position ], name: "weekly_route_member_order"
    add_check_constraint :weekly_route_members, "position > 0", name: "weekly_route_member_position"
    add_foreign_key :weekly_route_members, :weekly_route_templates, column: [ :company_id, :weekly_route_template_id ], primary_key: [ :company_id, :id ]
    add_foreign_key :weekly_route_members, :delivery_schedules, column: [ :company_id, :delivery_schedule_id ], primary_key: [ :company_id, :id ]

    create_table :weekly_route_exceptions do |t|
      t.bigint :company_id, null: false
      t.uuid :series_key, null: false
      t.date :scheduled_date, null: false
      t.string :kind, null: false
      t.timestamps
    end
    add_index :weekly_route_exceptions, [ :company_id, :series_key, :scheduled_date ], unique: true, name: "weekly_route_exception_unique"
    add_check_constraint :weekly_route_exceptions, "kind IN ('skip', 'stop')", name: "weekly_route_exception_kind"
    add_foreign_key :weekly_route_exceptions, :companies

    add_reference :delivery_runs, :weekly_route_template, foreign_key: false
    add_column :delivery_runs, :weekly_route_auto, :boolean, null: false, default: false
    add_column :delivery_runs, :weekly_route_warning, :text
    add_foreign_key :delivery_runs, :weekly_route_templates, column: [ :company_id, :weekly_route_template_id ], primary_key: [ :company_id, :id ]
  end
end
