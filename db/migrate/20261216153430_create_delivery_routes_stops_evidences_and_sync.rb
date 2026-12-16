class CreateDeliveryRoutesStopsEvidencesAndSync < ActiveRecord::Migration[8.1]
  def change
    create_table :delivery_routes do |t|
      t.references :company, null: false, foreign_key: true
      t.date :scheduled_date, null: false
      t.references :driver, foreign_key: { to_table: :users }
      t.references :vehicle, foreign_key: true
      t.string :name
      t.string :status, null: false, default: "draft"

      t.string :departure_time, null: false, default: "08:00"
      t.string :origin_type, null: false, default: "depot"
      t.boolean :return_to_depot, null: false, default: true

      t.decimal :estimated_distance_km, precision: 8, scale: 2
      t.integer :estimated_duration_minutes
      t.string :estimated_finish_time

      t.datetime :published_at
      t.datetime :started_at
      t.datetime :completed_at

      t.timestamps
    end

    add_index :delivery_routes, [ :company_id, :scheduled_date, :status ]
    add_index :delivery_routes, [ :company_id, :driver_id, :scheduled_date ]
    add_check_constraint :delivery_routes,
      "status IN ('draft', 'published', 'in_progress', 'completed', 'cancelled')",
      name: "delivery_routes_valid_status"
    add_check_constraint :delivery_routes,
      "origin_type IN ('depot', 'first_stop') AND departure_time ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'",
      name: "delivery_routes_valid_departure"

    create_table :stops do |t|
      t.references :company, null: false, foreign_key: true
      t.date :scheduled_date, null: false
      t.references :delivery_route, foreign_key: true
      t.references :customer, null: false, foreign_key: true
      t.references :customer_schedule, foreign_key: true

      t.integer :position, null: false, default: 0
      t.string :status, null: false, default: "pending"

      # Carga y cobranza flexibles (sin catálogo complejo de SKUs)
      t.string :remito_number
      t.text :merchandise_summary
      t.integer :packages_count
      t.decimal :weight_kg, precision: 10, scale: 2
      t.decimal :amount_to_collect, precision: 12, scale: 2
      t.text :notes

      # Ventana horaria efectiva del día + estimación
      t.string :time_window_mode, null: false, default: "any"
      t.time :preferred_time
      t.time :window_start
      t.time :window_end
      t.string :estimated_arrival_time
      t.boolean :out_of_window, null: false, default: false

      # Cierre de parada (PWA repartidor)
      t.string :failure_reason
      t.date :rescheduled_to_date
      t.decimal :collected_amount, precision: 12, scale: 2
      t.string :payment_method
      t.string :receiver_name
      t.text :driver_notes
      t.decimal :recorded_latitude, precision: 10, scale: 7
      t.decimal :recorded_longitude, precision: 10, scale: 7
      t.datetime :completed_at
      t.references :closed_by, foreign_key: { to_table: :users }

      t.timestamps
    end

    add_index :stops, [ :company_id, :scheduled_date, :delivery_route_id ]
    add_index :stops, [ :delivery_route_id, :position ]
    add_index :stops, [ :company_id, :scheduled_date, :customer_schedule_id ],
      unique: true,
      where: "customer_schedule_id IS NOT NULL",
      name: "index_stops_unique_daily_schedule"
    add_check_constraint :stops,
      "status IN ('pending', 'delivered', 'not_delivered', 'rescheduled', 'skipped')",
      name: "stops_valid_status"
    add_check_constraint :stops,
      "position >= 0",
      name: "stops_nonnegative_position"
    add_check_constraint :stops,
      "time_window_mode IN ('any', 'morning', 'afternoon', 'preferred', 'window')",
      name: "stops_valid_time_window_mode"
    add_check_constraint :stops,
      "failure_reason IS NULL OR failure_reason IN ('absent', 'closed', 'rejected', 'address_not_found', 'other')",
      name: "stops_valid_failure_reason"
    add_check_constraint :stops,
      "payment_method IS NULL OR payment_method IN ('cash', 'transfer', 'check', 'other')",
      name: "stops_valid_payment_method"

    create_table :stop_evidences do |t|
      t.references :company, null: false, foreign_key: true
      t.references :stop, null: false, foreign_key: true
      t.references :uploaded_by, null: false, foreign_key: { to_table: :users }
      t.uuid :operation_id, null: false
      t.uuid :evidence_uuid, null: false
      t.string :kind, null: false

      t.timestamps
    end

    add_index :stop_evidences, [ :company_id, :evidence_uuid ], unique: true
    add_index :stop_evidences, [ :stop_id ], unique: true, where: "kind = 'signature'", name: "index_stop_evidences_one_signature"
    add_check_constraint :stop_evidences,
      "kind IN ('photo', 'signature')",
      name: "stop_evidences_valid_kind"

    create_table :sync_operations do |t|
      t.references :company, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.uuid :operation_id, null: false
      t.string :action, null: false
      t.references :stop, foreign_key: true
      t.references :delivery_route, foreign_key: true
      t.jsonb :payload, null: false, default: {}
      t.string :status, null: false, default: "applied"
      t.string :error_message
      t.datetime :client_recorded_at
      t.datetime :processed_at

      t.timestamps
    end

    add_index :sync_operations, [ :company_id, :operation_id ], unique: true
    add_check_constraint :sync_operations,
      "action IN ('close_stop', 'start_route', 'finish_route')",
      name: "sync_operations_valid_action"
    add_check_constraint :sync_operations,
      "status IN ('applied', 'conflict', 'rejected')",
      name: "sync_operations_valid_status"
  end
end
