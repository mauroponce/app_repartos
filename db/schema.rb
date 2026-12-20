# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_19_232500) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "companies", force: :cascade do |t|
    t.string "name", null: false
    t.string "province_name", default: "Buenos Aires", null: false
    t.string "time_zone", default: "America/Argentina/Buenos_Aires", null: false
    t.string "depot_street"
    t.string "depot_street_number"
    t.bigint "depot_locality_id"
    t.decimal "depot_latitude", precision: 10, scale: 7
    t.decimal "depot_longitude", precision: 10, scale: 7
    t.boolean "depot_location_confirmed", default: false, null: false
    t.string "default_departure_time", default: "08:00", null: false
    t.integer "default_service_minutes", default: 10, null: false
    t.boolean "return_to_depot", default: true, null: false
    t.boolean "use_vehicles", default: true, null: false
    t.boolean "enforce_capacity", default: false, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["depot_locality_id"], name: "index_companies_on_depot_locality_id"
    t.check_constraint "default_departure_time::text ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'::text AND default_service_minutes >= 0 AND default_service_minutes <= 240", name: "companies_valid_routing_defaults"
    t.check_constraint "depot_latitude IS NULL AND depot_longitude IS NULL OR depot_latitude IS NOT NULL AND depot_longitude IS NOT NULL AND depot_latitude >= '-90'::integer::numeric AND depot_latitude <= 90::numeric AND depot_longitude >= '-180'::integer::numeric AND depot_longitude <= 180::numeric", name: "companies_valid_depot_coordinates"
  end

  create_table "customer_import_rows", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_import_id", null: false
    t.bigint "customer_id"
    t.integer "row_number", null: false
    t.jsonb "raw_data", default: {}, null: false
    t.string "normalized_name"
    t.string "normalized_phone"
    t.string "normalized_street"
    t.string "normalized_street_number"
    t.string "normalized_address_details"
    t.bigint "locality_id"
    t.decimal "latitude", precision: 10, scale: 7
    t.decimal "longitude", precision: 10, scale: 7
    t.string "location_status", default: "unlocated", null: false
    t.boolean "manually_confirmed", default: false, null: false
    t.string "gemini_notes"
    t.string "geocode_notes"
    t.boolean "excluded", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_customer_import_rows_on_company_id"
    t.index ["customer_id"], name: "index_customer_import_rows_on_customer_id"
    t.index ["customer_import_id", "location_status"], name: "idx_on_customer_import_id_location_status_4d34d97a85"
    t.index ["customer_import_id", "row_number"], name: "idx_on_customer_import_id_row_number_e6ae5208fb", unique: true
    t.index ["customer_import_id"], name: "index_customer_import_rows_on_customer_import_id"
    t.index ["locality_id"], name: "index_customer_import_rows_on_locality_id"
    t.check_constraint "latitude IS NULL AND longitude IS NULL OR latitude IS NOT NULL AND longitude IS NOT NULL AND latitude >= '-90'::integer::numeric AND latitude <= 90::numeric AND longitude >= '-180'::integer::numeric AND longitude <= 180::numeric", name: "customer_import_rows_valid_coordinates"
    t.check_constraint "location_status::text = ANY (ARRAY['confirmed'::character varying::text, 'needs_review'::character varying::text, 'unlocated'::character varying::text])", name: "customer_import_rows_valid_location_status"
  end

  create_table "customer_imports", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "uploaded_by_id", null: false
    t.string "status", default: "pending", null: false
    t.integer "total_rows", default: 0, null: false
    t.integer "processed_rows", default: 0, null: false
    t.integer "confirmed_count", default: 0, null: false
    t.integer "needs_review_count", default: 0, null: false
    t.integer "unlocated_count", default: 0, null: false
    t.text "error_message"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "created_at"], name: "index_customer_imports_on_company_id_and_created_at"
    t.index ["company_id"], name: "index_customer_imports_on_company_id"
    t.index ["uploaded_by_id"], name: "index_customer_imports_on_uploaded_by_id"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'normalizing'::character varying::text, 'geocoding'::character varying::text, 'ready_for_review'::character varying::text, 'committing'::character varying::text, 'completed'::character varying::text, 'failed'::character varying::text])", name: "customer_imports_valid_status"
  end

  create_table "customer_schedules", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.integer "weekday", null: false
    t.integer "interval_weeks", default: 1, null: false
    t.date "starts_on", null: false
    t.date "ends_on"
    t.string "time_window_mode"
    t.time "preferred_time"
    t.time "window_start"
    t.time "window_end"
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "active", "weekday"], name: "index_customer_schedules_on_company_id_and_active_and_weekday"
    t.index ["company_id"], name: "index_customer_schedules_on_company_id"
    t.index ["customer_id", "weekday"], name: "index_customer_schedules_on_customer_id_and_weekday"
    t.index ["customer_id"], name: "index_customer_schedules_on_customer_id"
    t.check_constraint "time_window_mode IS NULL OR (time_window_mode::text = ANY (ARRAY['any'::character varying::text, 'morning'::character varying::text, 'afternoon'::character varying::text, 'preferred'::character varying::text, 'window'::character varying::text]))", name: "customer_schedules_valid_time_mode"
    t.check_constraint "weekday >= 1 AND weekday <= 7 AND (interval_weeks = ANY (ARRAY[1, 2])) AND (ends_on IS NULL OR ends_on >= starts_on)", name: "customer_schedules_valid_recurrence"
    t.check_constraint "window_start IS NULL AND window_end IS NULL OR window_start IS NOT NULL AND window_end IS NOT NULL AND window_end > window_start", name: "customer_schedules_valid_time_range"
  end

  create_table "customers", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "name", limit: 120, null: false
    t.string "phone"
    t.string "street", null: false
    t.string "street_number"
    t.string "address_details"
    t.bigint "locality_id", null: false
    t.decimal "latitude", precision: 10, scale: 7
    t.decimal "longitude", precision: 10, scale: 7
    t.string "location_status", default: "unlocated", null: false
    t.boolean "location_manually_confirmed", default: false, null: false
    t.datetime "location_confirmed_at"
    t.bigint "usual_driver_id"
    t.string "time_window_mode", default: "any", null: false
    t.time "preferred_time"
    t.time "window_start"
    t.time "window_end"
    t.integer "default_packages_count"
    t.decimal "default_weight_kg", precision: 10, scale: 2
    t.text "notes"
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "active", "name"], name: "index_customers_on_company_id_and_active_and_name"
    t.index ["company_id", "location_status"], name: "index_customers_on_company_id_and_location_status"
    t.index ["company_id", "usual_driver_id"], name: "index_customers_on_company_id_and_usual_driver_id"
    t.index ["company_id"], name: "index_customers_on_company_id"
    t.index ["locality_id"], name: "index_customers_on_locality_id"
    t.index ["usual_driver_id"], name: "index_customers_on_usual_driver_id"
    t.check_constraint "NOT location_manually_confirmed OR location_status::text = 'confirmed'::text AND latitude IS NOT NULL AND longitude IS NOT NULL", name: "customers_manual_confirmation_integrity"
    t.check_constraint "latitude IS NULL AND longitude IS NULL OR latitude IS NOT NULL AND longitude IS NOT NULL AND latitude >= '-90'::integer::numeric AND latitude <= 90::numeric AND longitude >= '-180'::integer::numeric AND longitude <= 180::numeric", name: "customers_valid_coordinates"
    t.check_constraint "location_status::text = ANY (ARRAY['confirmed'::character varying::text, 'needs_review'::character varying::text, 'unlocated'::character varying::text])", name: "customers_valid_location_status"
    t.check_constraint "time_window_mode::text = ANY (ARRAY['any'::character varying::text, 'morning'::character varying::text, 'afternoon'::character varying::text, 'preferred'::character varying::text, 'window'::character varying::text])", name: "customers_valid_time_window_mode"
    t.check_constraint "window_start IS NULL AND window_end IS NULL OR window_start IS NOT NULL AND window_end IS NOT NULL AND window_end > window_start", name: "customers_valid_time_window_range"
  end

  create_table "delivery_route_events", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_route_id", null: false
    t.bigint "actor_id"
    t.string "actor_name", null: false
    t.bigint "driver_id"
    t.string "driver_name"
    t.string "vehicle_label"
    t.string "kind", null: false
    t.text "description", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "occurred_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_delivery_route_events_on_actor_id"
    t.index ["company_id"], name: "index_delivery_route_events_on_company_id"
    t.index ["delivery_route_id", "occurred_at"], name: "idx_delivery_route_events_on_route_and_occurred_at"
    t.index ["delivery_route_id"], name: "index_delivery_route_events_on_delivery_route_id"
    t.index ["driver_id"], name: "index_delivery_route_events_on_driver_id"
    t.check_constraint "kind::text = ANY (ARRAY['created'::character varying, 'published'::character varying, 'driver_changed'::character varying, 'vehicle_changed'::character varying, 'started'::character varying, 'incident_reported'::character varying, 'completed'::character varying]::text[])", name: "delivery_route_events_valid_kind"
  end

  create_table "delivery_routes", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.date "scheduled_date", null: false
    t.bigint "driver_id"
    t.bigint "vehicle_id"
    t.string "name"
    t.string "status", default: "draft", null: false
    t.string "departure_time", default: "08:00", null: false
    t.string "origin_type", default: "depot", null: false
    t.boolean "return_to_depot", default: true, null: false
    t.decimal "estimated_distance_km", precision: 8, scale: 2
    t.integer "estimated_duration_minutes"
    t.string "estimated_finish_time"
    t.datetime "published_at"
    t.datetime "started_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "driver_id", "scheduled_date"], name: "idx_on_company_id_driver_id_scheduled_date_a175d2bfca"
    t.index ["company_id", "scheduled_date", "status"], name: "idx_on_company_id_scheduled_date_status_648323980f"
    t.index ["company_id"], name: "index_delivery_routes_on_company_id"
    t.index ["driver_id"], name: "index_delivery_routes_on_driver_id"
    t.index ["vehicle_id"], name: "index_delivery_routes_on_vehicle_id"
    t.check_constraint "(origin_type::text = ANY (ARRAY['depot'::character varying::text, 'first_stop'::character varying::text])) AND departure_time::text ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'::text", name: "delivery_routes_valid_departure"
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying::text, 'published'::character varying::text, 'in_progress'::character varying::text, 'completed'::character varying::text, 'cancelled'::character varying::text])", name: "delivery_routes_valid_status"
  end

  create_table "driver_absences", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "driver_id", null: false
    t.bigint "replacement_driver_id"
    t.date "starts_on", null: false
    t.date "ends_on", null: false
    t.string "reason", default: "day_off", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "driver_id", "starts_on"], name: "idx_on_company_id_driver_id_starts_on_71d04fc976"
    t.index ["company_id", "starts_on", "ends_on"], name: "index_driver_absences_on_company_id_and_starts_on_and_ends_on"
    t.index ["company_id"], name: "index_driver_absences_on_company_id"
    t.index ["driver_id"], name: "index_driver_absences_on_driver_id"
    t.index ["replacement_driver_id"], name: "index_driver_absences_on_replacement_driver_id"
    t.check_constraint "ends_on >= starts_on AND (replacement_driver_id IS NULL OR replacement_driver_id <> driver_id)", name: "driver_absences_valid_range_and_replacement"
    t.check_constraint "reason::text = ANY (ARRAY['sick'::character varying::text, 'vacation'::character varying::text, 'day_off'::character varying::text, 'other'::character varying::text])", name: "driver_absences_valid_reason"
  end

  create_table "incident_causes", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "code"
    t.string "name", limit: 80, null: false
    t.string "category", null: false
    t.integer "position", default: 0, null: false
    t.boolean "default_urgent", default: false, null: false
    t.boolean "requires_notes", default: false, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "company_id, category, lower((name)::text)", name: "index_incident_causes_unique_name_per_category", unique: true
    t.index ["company_id", "category", "position"], name: "index_incident_causes_on_company_category_position"
    t.index ["company_id"], name: "index_incident_causes_on_company_id"
    t.check_constraint "\"position\" >= 0", name: "incident_causes_nonnegative_position"
    t.check_constraint "category::text = ANY (ARRAY['visit'::character varying, 'goods'::character varying, 'route'::character varying]::text[])", name: "incident_causes_valid_category"
  end

  create_table "incident_events", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "incident_id", null: false
    t.bigint "actor_id"
    t.string "actor_name", null: false
    t.string "kind", null: false
    t.text "description", null: false
    t.datetime "occurred_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_incident_events_on_actor_id"
    t.index ["company_id"], name: "index_incident_events_on_company_id"
    t.index ["incident_id", "occurred_at"], name: "index_incident_events_on_incident_id_and_occurred_at"
    t.index ["incident_id"], name: "index_incident_events_on_incident_id"
    t.check_constraint "kind::text = ANY (ARRAY['reported'::character varying, 'taken'::character varying, 'note'::character varying, 'rescheduled'::character varying, 'resolved'::character varying, 'dismissed'::character varying]::text[])", name: "incident_events_valid_kind"
  end

  create_table "incidents", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_route_id", null: false
    t.bigint "stop_id"
    t.bigint "rescheduled_stop_id"
    t.bigint "incident_cause_id"
    t.bigint "reported_by_id"
    t.string "reported_by_name", null: false
    t.string "reported_by_role", default: "admin", null: false
    t.bigint "driver_id"
    t.string "driver_name", null: false
    t.string "driver_color", default: "#2362d4", null: false
    t.bigint "vehicle_id"
    t.string "vehicle_label"
    t.date "scheduled_date", null: false
    t.string "category", null: false
    t.string "cause_name", null: false
    t.string "outcome", null: false
    t.string "status", default: "open", null: false
    t.boolean "urgent", default: false, null: false
    t.boolean "vehicle_blocked", default: false, null: false
    t.text "notes"
    t.integer "delivered_packages_count"
    t.integer "pending_packages_count"
    t.text "pending_merchandise_summary"
    t.decimal "latitude", precision: 10, scale: 7
    t.decimal "longitude", precision: 10, scale: 7
    t.uuid "operation_id"
    t.datetime "reported_at", null: false
    t.datetime "resolved_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "operation_id"], name: "index_incidents_on_company_id_and_operation_id", unique: true, where: "(operation_id IS NOT NULL)"
    t.index ["company_id", "scheduled_date"], name: "index_incidents_on_company_id_and_scheduled_date"
    t.index ["company_id", "status", "urgent", "reported_at"], name: "index_incidents_on_company_status_urgent_reported"
    t.index ["company_id"], name: "index_incidents_on_company_id"
    t.index ["delivery_route_id"], name: "index_incidents_on_delivery_route_id"
    t.index ["driver_id"], name: "index_incidents_on_driver_id"
    t.index ["incident_cause_id"], name: "index_incidents_on_incident_cause_id"
    t.index ["reported_by_id"], name: "index_incidents_on_reported_by_id"
    t.index ["rescheduled_stop_id"], name: "index_incidents_on_rescheduled_stop_id"
    t.index ["stop_id"], name: "index_incidents_on_stop_id"
    t.index ["vehicle_id"], name: "index_incidents_on_vehicle_id"
    t.check_constraint "(delivered_packages_count IS NULL OR delivered_packages_count >= 0) AND (pending_packages_count IS NULL OR pending_packages_count >= 0)", name: "incidents_nonnegative_packages"
    t.check_constraint "category::text = ANY (ARRAY['visit'::character varying, 'goods'::character varying, 'route'::character varying]::text[])", name: "incidents_valid_category"
    t.check_constraint "latitude IS NULL AND longitude IS NULL OR latitude IS NOT NULL AND longitude IS NOT NULL AND latitude >= '-90'::integer::numeric AND latitude <= 90::numeric AND longitude >= '-180'::integer::numeric AND longitude <= 180::numeric", name: "incidents_valid_coordinates"
    t.check_constraint "outcome::text = ANY (ARRAY['not_delivered'::character varying, 'partial'::character varying, 'pending_visit'::character varying, 'route_issue'::character varying]::text[])", name: "incidents_valid_outcome"
    t.check_constraint "reported_by_role::text = ANY (ARRAY['super_admin'::character varying, 'admin'::character varying, 'driver'::character varying]::text[])", name: "incidents_valid_reported_by_role"
    t.check_constraint "status::text = ANY (ARRAY['open'::character varying, 'in_progress'::character varying, 'resolved'::character varying, 'dismissed'::character varying]::text[])", name: "incidents_valid_status"
  end

  create_table "localities", force: :cascade do |t|
    t.string "province_code", null: false
    t.string "province_name", null: false
    t.string "name", null: false
    t.string "normalized_name", null: false
    t.decimal "latitude", precision: 10, scale: 7
    t.decimal "longitude", precision: 10, scale: 7
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "georef_id"
    t.string "department_name"
    t.boolean "name_ambiguous", default: false, null: false
    t.index ["georef_id"], name: "index_localities_on_georef_id", unique: true
    t.index ["province_code"], name: "index_localities_on_province_code"
    t.index ["province_name", "normalized_name"], name: "index_localities_on_province_name_and_normalized_name"
    t.index ["province_name"], name: "index_localities_on_province_name"
  end

  create_table "sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "stop_evidences", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "stop_id", null: false
    t.bigint "uploaded_by_id", null: false
    t.uuid "operation_id", null: false
    t.uuid "evidence_uuid", null: false
    t.string "kind", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "evidence_uuid"], name: "index_stop_evidences_on_company_id_and_evidence_uuid", unique: true
    t.index ["company_id"], name: "index_stop_evidences_on_company_id"
    t.index ["stop_id"], name: "index_stop_evidences_on_stop_id"
    t.index ["stop_id"], name: "index_stop_evidences_one_signature", unique: true, where: "((kind)::text = 'signature'::text)"
    t.index ["uploaded_by_id"], name: "index_stop_evidences_on_uploaded_by_id"
    t.check_constraint "kind::text = ANY (ARRAY['photo'::character varying, 'signature'::character varying, 'attachment'::character varying]::text[])", name: "stop_evidences_valid_kind"
  end

  create_table "stops", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.date "scheduled_date", null: false
    t.bigint "delivery_route_id"
    t.bigint "customer_id", null: false
    t.bigint "customer_schedule_id"
    t.integer "position", default: 0, null: false
    t.string "status", default: "pending", null: false
    t.string "remito_number"
    t.text "merchandise_summary"
    t.integer "packages_count"
    t.decimal "weight_kg", precision: 10, scale: 2
    t.decimal "amount_to_collect", precision: 12, scale: 2
    t.text "notes"
    t.string "time_window_mode", default: "any", null: false
    t.time "preferred_time"
    t.time "window_start"
    t.time "window_end"
    t.string "estimated_arrival_time"
    t.boolean "out_of_window", default: false, null: false
    t.string "failure_reason"
    t.date "rescheduled_to_date"
    t.decimal "collected_amount", precision: 12, scale: 2
    t.string "payment_method"
    t.string "receiver_name"
    t.text "driver_notes"
    t.decimal "recorded_latitude", precision: 10, scale: 7
    t.decimal "recorded_longitude", precision: 10, scale: 7
    t.datetime "completed_at"
    t.bigint "closed_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["closed_by_id"], name: "index_stops_on_closed_by_id"
    t.index ["company_id", "scheduled_date", "customer_schedule_id"], name: "index_stops_unique_daily_schedule", unique: true, where: "(customer_schedule_id IS NOT NULL)"
    t.index ["company_id", "scheduled_date", "delivery_route_id"], name: "idx_on_company_id_scheduled_date_delivery_route_id_31b4899cef"
    t.index ["company_id"], name: "index_stops_on_company_id"
    t.index ["customer_id"], name: "index_stops_on_customer_id"
    t.index ["customer_schedule_id"], name: "index_stops_on_customer_schedule_id"
    t.index ["delivery_route_id", "position"], name: "index_stops_on_delivery_route_id_and_position"
    t.index ["delivery_route_id"], name: "index_stops_on_delivery_route_id"
    t.check_constraint "\"position\" >= 0", name: "stops_nonnegative_position"
    t.check_constraint "failure_reason IS NULL OR (failure_reason::text = ANY (ARRAY['absent'::character varying::text, 'closed'::character varying::text, 'rejected'::character varying::text, 'address_not_found'::character varying::text, 'other'::character varying::text]))", name: "stops_valid_failure_reason"
    t.check_constraint "payment_method IS NULL OR (payment_method::text = ANY (ARRAY['cash'::character varying::text, 'transfer'::character varying::text, 'check'::character varying::text, 'other'::character varying::text]))", name: "stops_valid_payment_method"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'delivered'::character varying, 'partially_delivered'::character varying, 'not_delivered'::character varying, 'rescheduled'::character varying, 'skipped'::character varying]::text[])", name: "stops_valid_status"
    t.check_constraint "time_window_mode::text = ANY (ARRAY['any'::character varying::text, 'morning'::character varying::text, 'afternoon'::character varying::text, 'preferred'::character varying::text, 'window'::character varying::text])", name: "stops_valid_time_window_mode"
  end

  create_table "sync_operations", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id", null: false
    t.uuid "operation_id", null: false
    t.string "action", null: false
    t.bigint "stop_id"
    t.bigint "delivery_route_id"
    t.jsonb "payload", default: {}, null: false
    t.string "status", default: "applied", null: false
    t.string "error_message"
    t.datetime "client_recorded_at"
    t.datetime "processed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "operation_id"], name: "index_sync_operations_on_company_id_and_operation_id", unique: true
    t.index ["company_id"], name: "index_sync_operations_on_company_id"
    t.index ["delivery_route_id"], name: "index_sync_operations_on_delivery_route_id"
    t.index ["stop_id"], name: "index_sync_operations_on_stop_id"
    t.index ["user_id"], name: "index_sync_operations_on_user_id"
    t.check_constraint "action::text = ANY (ARRAY['close_stop'::character varying::text, 'start_route'::character varying::text, 'finish_route'::character varying::text])", name: "sync_operations_valid_action"
    t.check_constraint "status::text = ANY (ARRAY['applied'::character varying::text, 'conflict'::character varying::text, 'rejected'::character varying::text])", name: "sync_operations_valid_status"
  end

  create_table "users", force: :cascade do |t|
    t.bigint "company_id"
    t.string "name", null: false
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.string "role", default: "driver", null: false
    t.string "phone"
    t.string "color", default: "#2362d4", null: false
    t.bigint "usual_vehicle_id"
    t.jsonb "work_schedule", default: {}, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "role", "active"], name: "index_users_on_company_id_and_role_and_active"
    t.index ["company_id"], name: "index_users_on_company_id"
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
    t.index ["usual_vehicle_id"], name: "index_users_on_usual_vehicle_id"
    t.check_constraint "role::text = 'super_admin'::text OR company_id IS NOT NULL", name: "users_tenant_required_unless_super_admin"
    t.check_constraint "role::text = ANY (ARRAY['super_admin'::character varying::text, 'admin'::character varying::text, 'driver'::character varying::text])", name: "users_valid_role"
  end

  create_table "vehicles", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "name", null: false
    t.string "license_plate"
    t.string "vehicle_type", default: "van", null: false
    t.integer "capacity_packages"
    t.decimal "capacity_weight_kg", precision: 10, scale: 2
    t.string "status", default: "active", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "license_plate"], name: "index_vehicles_on_company_id_and_license_plate", unique: true, where: "(license_plate IS NOT NULL)"
    t.index ["company_id", "status"], name: "index_vehicles_on_company_id_and_status"
    t.index ["company_id"], name: "index_vehicles_on_company_id"
    t.check_constraint "(capacity_packages IS NULL OR capacity_packages > 0) AND (capacity_weight_kg IS NULL OR capacity_weight_kg > 0::numeric)", name: "vehicles_positive_capacities"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'maintenance'::character varying::text, 'inactive'::character varying::text])", name: "vehicles_valid_status"
    t.check_constraint "vehicle_type::text = ANY (ARRAY['van'::character varying::text, 'truck'::character varying::text, 'car'::character varying::text, 'motorcycle'::character varying::text, 'other'::character varying::text])", name: "vehicles_valid_type"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "companies", "localities", column: "depot_locality_id"
  add_foreign_key "customer_import_rows", "companies"
  add_foreign_key "customer_import_rows", "customer_imports"
  add_foreign_key "customer_import_rows", "customers"
  add_foreign_key "customer_import_rows", "localities"
  add_foreign_key "customer_imports", "companies"
  add_foreign_key "customer_imports", "users", column: "uploaded_by_id"
  add_foreign_key "customer_schedules", "companies"
  add_foreign_key "customer_schedules", "customers"
  add_foreign_key "customers", "companies"
  add_foreign_key "customers", "localities"
  add_foreign_key "customers", "users", column: "usual_driver_id"
  add_foreign_key "delivery_route_events", "companies"
  add_foreign_key "delivery_route_events", "delivery_routes"
  add_foreign_key "delivery_route_events", "users", column: "actor_id"
  add_foreign_key "delivery_route_events", "users", column: "driver_id"
  add_foreign_key "delivery_routes", "companies"
  add_foreign_key "delivery_routes", "users", column: "driver_id"
  add_foreign_key "delivery_routes", "vehicles"
  add_foreign_key "driver_absences", "companies"
  add_foreign_key "driver_absences", "users", column: "driver_id"
  add_foreign_key "driver_absences", "users", column: "replacement_driver_id"
  add_foreign_key "incident_causes", "companies"
  add_foreign_key "incident_events", "companies"
  add_foreign_key "incident_events", "incidents"
  add_foreign_key "incident_events", "users", column: "actor_id"
  add_foreign_key "incidents", "companies"
  add_foreign_key "incidents", "delivery_routes"
  add_foreign_key "incidents", "incident_causes"
  add_foreign_key "incidents", "stops"
  add_foreign_key "incidents", "stops", column: "rescheduled_stop_id"
  add_foreign_key "incidents", "users", column: "driver_id"
  add_foreign_key "incidents", "users", column: "reported_by_id"
  add_foreign_key "incidents", "vehicles"
  add_foreign_key "sessions", "users"
  add_foreign_key "stop_evidences", "companies"
  add_foreign_key "stop_evidences", "stops"
  add_foreign_key "stop_evidences", "users", column: "uploaded_by_id"
  add_foreign_key "stops", "companies"
  add_foreign_key "stops", "customer_schedules"
  add_foreign_key "stops", "customers"
  add_foreign_key "stops", "delivery_routes"
  add_foreign_key "stops", "users", column: "closed_by_id"
  add_foreign_key "sync_operations", "companies"
  add_foreign_key "sync_operations", "delivery_routes"
  add_foreign_key "sync_operations", "stops"
  add_foreign_key "sync_operations", "users"
  add_foreign_key "users", "companies"
  add_foreign_key "users", "vehicles", column: "usual_vehicle_id"
  add_foreign_key "vehicles", "companies"
end
