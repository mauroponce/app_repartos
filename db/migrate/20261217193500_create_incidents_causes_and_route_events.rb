class CreateIncidentsCausesAndRouteEvents < ActiveRecord::Migration[8.1]
  DEFAULT_CAUSES = [
    [ "closed", "Local cerrado", "visit", false, false ],
    [ "absent", "Cliente ausente", "visit", false, false ],
    [ "address", "Dirección incorrecta", "visit", false, true ],
    [ "reject", "Rechazo del pedido", "visit", false, false ],
    [ "pay", "Problema de cobro", "visit", false, false ],
    [ "access", "No se puede ingresar", "visit", false, false ],
    [ "other", "Otro motivo", "visit", false, true ],
    [ "short", "Faltante de mercadería", "goods", false, false ],
    [ "damage", "Producto dañado", "goods", false, false ],
    [ "wrong", "Producto equivocado", "goods", false, false ],
    [ "other_goods", "Otro problema de mercadería", "goods", false, true ],
    [ "vehicle", "Avería del vehículo", "route", true, false ],
    [ "delay", "Demora en el recorrido", "route", false, false ],
    [ "traffic", "Calle cortada", "route", false, false ],
    [ "accident", "Accidente", "route", true, false ],
    [ "security", "Problema de seguridad", "route", true, false ],
    [ "other_route", "Otro problema en ruta", "route", false, true ]
  ].freeze

  def up
    create_table :incident_causes do |t|
      t.references :company, null: false, foreign_key: true
      t.string :code
      t.string :name, limit: 80, null: false
      t.string :category, null: false
      t.integer :position, default: 0, null: false
      t.boolean :default_urgent, default: false, null: false
      t.boolean :requires_notes, default: false, null: false
      t.boolean :active, default: true, null: false
      t.timestamps
    end

    add_index :incident_causes, [ :company_id, :category, :position ], name: "index_incident_causes_on_company_category_position"
    add_index :incident_causes, "company_id, category, lower(name)", unique: true, name: "index_incident_causes_unique_name_per_category"
    add_check_constraint :incident_causes, "category IN ('visit', 'goods', 'route')", name: "incident_causes_valid_category"
    add_check_constraint :incident_causes, "\"position\" >= 0", name: "incident_causes_nonnegative_position"

    create_table :incidents do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_route, null: false, foreign_key: true
      t.references :stop, foreign_key: true
      t.references :rescheduled_stop, foreign_key: { to_table: :stops }
      t.references :incident_cause, foreign_key: true
      t.references :reported_by, foreign_key: { to_table: :users }
      t.string :reported_by_name, null: false
      t.string :reported_by_role, default: "admin", null: false
      t.references :driver, foreign_key: { to_table: :users }
      t.string :driver_name, null: false
      t.string :driver_color, default: "#2362d4", null: false
      t.references :vehicle, foreign_key: true
      t.string :vehicle_label
      t.date :scheduled_date, null: false
      t.string :category, null: false
      t.string :cause_name, null: false
      t.string :outcome, null: false
      t.string :status, default: "open", null: false
      t.boolean :urgent, default: false, null: false
      t.boolean :vehicle_blocked, default: false, null: false
      t.text :notes
      t.integer :delivered_packages_count
      t.integer :pending_packages_count
      t.text :pending_merchandise_summary
      t.decimal :latitude, precision: 10, scale: 7
      t.decimal :longitude, precision: 10, scale: 7
      t.uuid :operation_id
      t.datetime :reported_at, null: false
      t.datetime :resolved_at
      t.timestamps
    end

    add_index :incidents, [ :company_id, :status, :urgent, :reported_at ], name: "index_incidents_on_company_status_urgent_reported"
    add_index :incidents, [ :company_id, :scheduled_date ], name: "index_incidents_on_company_id_and_scheduled_date"
    add_index :incidents, [ :company_id, :operation_id ], unique: true, where: "(operation_id IS NOT NULL)", name: "index_incidents_on_company_id_and_operation_id"
    add_check_constraint :incidents, "category IN ('visit', 'goods', 'route')", name: "incidents_valid_category"
    add_check_constraint :incidents, "outcome IN ('not_delivered', 'partial', 'pending_visit', 'route_issue')", name: "incidents_valid_outcome"
    add_check_constraint :incidents, "status IN ('open', 'in_progress', 'resolved', 'dismissed')", name: "incidents_valid_status"
    add_check_constraint :incidents, "reported_by_role IN ('super_admin', 'admin', 'driver')", name: "incidents_valid_reported_by_role"
    add_check_constraint :incidents, "(delivered_packages_count IS NULL OR delivered_packages_count >= 0) AND (pending_packages_count IS NULL OR pending_packages_count >= 0)", name: "incidents_nonnegative_packages"
    add_check_constraint :incidents, "latitude IS NULL AND longitude IS NULL OR latitude IS NOT NULL AND longitude IS NOT NULL AND latitude >= -90 AND latitude <= 90 AND longitude >= -180 AND longitude <= 180", name: "incidents_valid_coordinates"

    create_table :incident_events do |t|
      t.references :company, null: false, foreign_key: true
      t.references :incident, null: false, foreign_key: true
      t.references :actor, foreign_key: { to_table: :users }
      t.string :actor_name, null: false
      t.string :kind, null: false
      t.text :description, null: false
      t.datetime :occurred_at, null: false
      t.timestamps
    end

    add_index :incident_events, [ :incident_id, :occurred_at ], name: "index_incident_events_on_incident_id_and_occurred_at"
    add_check_constraint :incident_events, "kind IN ('reported', 'taken', 'note', 'rescheduled', 'resolved', 'dismissed')", name: "incident_events_valid_kind"

    create_table :delivery_route_events do |t|
      t.references :company, null: false, foreign_key: true
      t.references :delivery_route, null: false, foreign_key: true
      t.references :actor, foreign_key: { to_table: :users }
      t.string :actor_name, null: false
      t.references :driver, foreign_key: { to_table: :users }
      t.string :driver_name
      t.string :vehicle_label
      t.string :kind, null: false
      t.text :description, null: false
      t.jsonb :metadata, default: {}, null: false
      t.datetime :occurred_at, null: false
      t.timestamps
    end

    add_index :delivery_route_events, [ :delivery_route_id, :occurred_at ], name: "idx_delivery_route_events_on_route_and_occurred_at"
    add_check_constraint :delivery_route_events, "kind IN ('created', 'published', 'driver_changed', 'vehicle_changed', 'started', 'incident_reported', 'completed')", name: "delivery_route_events_valid_kind"

    remove_check_constraint :stops, name: "stops_valid_status"
    add_check_constraint :stops, "status IN ('pending', 'delivered', 'partially_delivered', 'not_delivered', 'rescheduled', 'skipped')", name: "stops_valid_status"

    seed_default_causes_for_existing_companies!
  end

  def down
    execute("UPDATE stops SET status = 'not_delivered' WHERE status = 'partially_delivered'")
    remove_check_constraint :stops, name: "stops_valid_status"
    add_check_constraint :stops, "status IN ('pending', 'delivered', 'not_delivered', 'rescheduled', 'skipped')", name: "stops_valid_status"

    drop_table :delivery_route_events
    drop_table :incident_events
    drop_table :incidents
    drop_table :incident_causes
  end

  private

  def seed_default_causes_for_existing_companies!
    now = Time.current
    company_ids = select_values("SELECT id FROM companies")
    return if company_ids.empty?

    rows = []
    company_ids.each do |company_id|
      positions = Hash.new(0)
      DEFAULT_CAUSES.each do |code, name, category, urgent, requires_notes|
        pos = positions[category]
        positions[category] += 1
        rows << {
          company_id: company_id,
          code: code,
          name: name,
          category: category,
          position: pos,
          default_urgent: urgent,
          requires_notes: requires_notes,
          active: true,
          created_at: now,
          updated_at: now
        }
      end
    end

    execute(
      "INSERT INTO incident_causes (company_id, code, name, category, position, default_urgent, requires_notes, active, created_at, updated_at) VALUES " +
      rows.map do |r|
        "(#{r[:company_id].to_i}, #{connection.quote(r[:code])}, #{connection.quote(r[:name])}, #{connection.quote(r[:category])}, #{r[:position].to_i}, #{connection.quote(r[:default_urgent])}, #{connection.quote(r[:requires_notes])}, #{connection.quote(r[:active])}, #{connection.quote(r[:created_at])}, #{connection.quote(r[:updated_at])})"
      end.join(", ")
    )
  end
end
