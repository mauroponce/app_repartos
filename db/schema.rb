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

ActiveRecord::Schema[8.1].define(version: 2026_12_15_013000) do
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
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "time_zone", default: "America/Argentina/Buenos_Aires", null: false
    t.decimal "depot_latitude", precision: 10, scale: 7
    t.decimal "depot_longitude", precision: 10, scale: 7
    t.string "routing_departure", default: "08:00", null: false
    t.boolean "routing_return_to_depot", default: false, null: false
    t.integer "routing_preferred_tolerance", default: 15, null: false
    t.integer "routing_service_minutes", default: 10, null: false
    t.string "province", default: "Buenos Aires", null: false
    t.bigint "primary_administrator_id"
    t.integer "routing_workday_minutes"
    t.boolean "vehicles_enabled", default: false, null: false
    t.boolean "capacity_control_enabled", default: true, null: false
    t.boolean "work_schedule_enabled", default: true, null: false
    t.integer "reload_minutes", default: 15, null: false
    t.string "country_code", limit: 2, default: "ar", null: false
    t.index ["primary_administrator_id"], name: "index_companies_on_primary_administrator_id"
    t.check_constraint "country_code::text = ''::text OR country_code::text ~ '^[a-z]{2}$'::text", name: "companies_country_code_valid"
    t.check_constraint "depot_latitude IS NULL AND depot_longitude IS NULL OR depot_latitude IS NOT NULL AND depot_longitude IS NOT NULL AND depot_latitude >= '-90'::integer::numeric AND depot_latitude <= 90::numeric AND depot_longitude >= '-180'::integer::numeric AND depot_longitude <= 180::numeric", name: "company_depot_coordinates"
    t.check_constraint "length(btrim(province::text)) > 0 AND length(province::text) <= 100", name: "company_province_present"
    t.check_constraint "reload_minutes >= 0 AND reload_minutes <= 180", name: "companies_reload_minutes_valid"
    t.check_constraint "routing_preferred_tolerance >= 0 AND routing_preferred_tolerance <= 120 AND routing_service_minutes >= 0 AND routing_service_minutes <= 240 AND routing_departure::text ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'::text AND (NOT routing_return_to_depot OR depot_latitude IS NOT NULL)", name: "company_routing_settings"
    t.check_constraint "routing_workday_minutes IS NULL OR routing_workday_minutes >= 60 AND routing_workday_minutes <= 1440", name: "company_routing_workday_minutes"
  end

  create_table "customer_import_rows", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_import_id", null: false
    t.bigint "customer_id"
    t.integer "number", null: false
    t.jsonb "original", default: [], null: false
    t.jsonb "data", default: {}, null: false
    t.jsonb "normalized", default: {}, null: false
    t.jsonb "candidates", default: [], null: false
    t.jsonb "issues", default: [], null: false
    t.jsonb "warnings", default: [], null: false
    t.jsonb "duplicates", default: [], null: false
    t.string "address_key"
    t.string "duplicate_key"
    t.string "precision", default: "unlocated", null: false
    t.string "review_state", default: "pending", null: false
    t.string "provider"
    t.decimal "latitude", precision: 10, scale: 7
    t.decimal "longitude", precision: 11, scale: 7
    t.boolean "excluded", default: false, null: false
    t.boolean "manual_confirmation", default: false, null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "processed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "customer_import_id, ((data ->> 'external_code'::text))", name: "customer_import_rows_external_code"
    t.index ["company_id"], name: "index_customer_import_rows_on_company_id"
    t.index ["customer_id"], name: "customer_import_rows_created_customer", unique: true, where: "(customer_id IS NOT NULL)"
    t.index ["customer_id"], name: "index_customer_import_rows_on_customer_id"
    t.index ["customer_import_id", "address_key"], name: "customer_import_rows_addresses"
    t.index ["customer_import_id", "duplicate_key"], name: "customer_import_rows_duplicates"
    t.index ["customer_import_id", "number"], name: "index_customer_import_rows_on_customer_import_id_and_number", unique: true
    t.index ["customer_import_id", "precision", "id"], name: "customer_import_rows_precision"
    t.index ["customer_import_id", "processed_at", "id"], name: "customer_import_rows_pending"
    t.index ["customer_import_id"], name: "index_customer_import_rows_on_customer_import_id"
    t.check_constraint "(\"precision\"::text = ANY (ARRAY['reliable'::character varying::text, 'approximate'::character varying::text, 'ambiguous'::character varying::text, 'unlocated'::character varying::text])) AND (review_state::text = ANY (ARRAY['pending'::character varying::text, 'automatic'::character varying::text, 'manual'::character varying::text, 'unlocated'::character varying::text]))", name: "customer_import_row_states"
    t.check_constraint "NOT manual_confirmation OR review_state::text = 'manual'::text AND latitude IS NOT NULL AND longitude IS NOT NULL", name: "customer_import_row_manual"
    t.check_constraint "latitude IS NULL AND longitude IS NULL OR latitude IS NOT NULL AND longitude IS NOT NULL AND latitude >= '-90'::integer::numeric AND latitude <= 90::numeric AND longitude >= '-180'::integer::numeric AND longitude <= 180::numeric", name: "customer_import_row_coordinates"
    t.check_constraint "review_state::text <> 'automatic'::text OR \"precision\"::text = 'reliable'::text AND latitude IS NOT NULL AND longitude IS NOT NULL", name: "customer_import_row_automatic"
  end

  create_table "customer_imports", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.jsonb "headers", default: [], null: false
    t.jsonb "rows", default: [], null: false
    t.jsonb "mapping", default: {}, null: false
    t.jsonb "excluded_rows", default: [], null: false
    t.boolean "overwrite_blanks", default: false, null: false
    t.jsonb "summary", default: {}, null: false
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "initiated_by_id"
    t.string "state", default: "legacy", null: false
    t.integer "generation", default: 0, null: false
    t.jsonb "sheet_names", default: [], null: false
    t.integer "sheet_index", default: 0, null: false
    t.integer "header_row", default: 1, null: false
    t.jsonb "geographic_context", default: {}, null: false
    t.integer "total_rows", default: 0, null: false
    t.integer "processed_rows", default: 0, null: false
    t.text "last_error"
    t.datetime "heartbeat_at"
    t.index ["company_id", "id"], name: "index_customer_imports_on_company_id_and_id", unique: true
    t.index ["company_id"], name: "index_customer_imports_on_company_id"
    t.index ["initiated_by_id"], name: "index_customer_imports_on_initiated_by_id"
    t.index ["state", "heartbeat_at"], name: "index_customer_imports_on_state_and_heartbeat_at"
    t.check_constraint "state::text = ANY (ARRAY['legacy'::character varying::text, 'reading'::character varying::text, 'mapping'::character varying::text, 'preparing'::character varying::text, 'processing'::character varying::text, 'review'::character varying::text, 'importing'::character varying::text, 'completed'::character varying::text, 'cancelled'::character varying::text, 'failed'::character varying::text])", name: "customer_import_state"
    t.check_constraint "total_rows >= 0 AND processed_rows >= 0 AND processed_rows <= total_rows AND generation >= 0", name: "customer_import_progress"
  end

  create_table "customers", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "name", limit: 90, null: false
    t.string "contact"
    t.string "phone"
    t.string "email"
    t.string "address", null: false
    t.string "city", null: false
    t.string "status", default: "active", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "latitude", precision: 10, scale: 7
    t.decimal "longitude", precision: 10, scale: 7
    t.string "external_code"
    t.string "location_verification", default: "legacy", null: false
    t.string "geocoding_precision"
    t.datetime "geocoding_checked_at"
    t.string "import_identity_key"
    t.jsonb "geocoding_review", default: {}, null: false
    t.datetime "geocoding_requested_at"
    t.text "notes"
    t.time "usual_preferred_time"
    t.time "usual_window_start"
    t.time "usual_window_end"
    t.index ["company_id", "external_code"], name: "index_customers_on_company_id_and_external_code", unique: true, where: "(external_code IS NOT NULL)"
    t.index ["company_id", "id"], name: "index_customers_on_company_id_and_id", unique: true
    t.index ["company_id", "import_identity_key"], name: "index_customers_on_company_id_and_import_identity_key"
    t.index ["company_id", "name", "id"], name: "index_customers_on_company_id_and_name_and_id"
    t.index ["company_id", "status"], name: "index_customers_on_company_id_and_status"
    t.index ["company_id"], name: "index_customers_on_company_id"
    t.index ["geocoding_requested_at", "geocoding_checked_at"], name: "customers_pending_geocode", where: "(geocoding_requested_at IS NOT NULL)"
    t.check_constraint "external_code IS NULL OR length(btrim(external_code::text)) > 0 AND length(external_code::text) <= 255", name: "customers_external_code_present"
    t.check_constraint "latitude IS NULL AND longitude IS NULL OR latitude IS NOT NULL AND longitude IS NOT NULL AND latitude >= '-90'::integer::numeric AND latitude <= 90::numeric AND longitude >= '-180'::integer::numeric AND longitude <= 180::numeric", name: "customers_valid_coordinates"
    t.check_constraint "location_verification::text = ANY (ARRAY['legacy'::character varying::text, 'pending'::character varying::text, 'provided'::character varying::text, 'reliable'::character varying::text, 'manual'::character varying::text])", name: "customers_location_verification"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'inactive'::character varying::text])", name: "customers_valid_status"
    t.check_constraint "usual_preferred_time IS NULL AND usual_window_start IS NULL AND usual_window_end IS NULL OR usual_preferred_time IS NOT NULL AND usual_window_start IS NULL AND usual_window_end IS NULL OR usual_preferred_time IS NULL AND usual_window_start IS NOT NULL AND usual_window_end IS NOT NULL AND usual_window_end > usual_window_start", name: "customers_valid_receiving_hours"
  end

  create_table "delivery_dispatch_changes", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id", null: false
    t.bigint "delivery_order_id", null: false
    t.jsonb "before_data", null: false
    t.jsonb "after_data", null: false
    t.string "reason", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_delivery_dispatch_changes_on_company_id"
    t.index ["delivery_order_id"], name: "index_delivery_dispatch_changes_on_delivery_order_id"
    t.index ["user_id"], name: "index_delivery_dispatch_changes_on_user_id"
  end

  create_table "delivery_evidences", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id", null: false
    t.bigint "driver_sync_operation_id"
    t.bigint "visit_id", null: false
    t.uuid "operation_id", null: false
    t.uuid "evidence_uuid", null: false
    t.string "kind", null: false
    t.string "sha256", null: false
    t.datetime "purged_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "user_id", "evidence_uuid"], name: "evidence_unique_uuid", unique: true
    t.index ["company_id", "user_id", "operation_id"], name: "evidence_one_signature", unique: true, where: "((kind)::text = 'signature'::text)"
    t.index ["company_id", "user_id", "operation_id"], name: "evidence_operation"
    t.index ["company_id"], name: "index_delivery_evidences_on_company_id"
    t.index ["driver_sync_operation_id"], name: "index_delivery_evidences_on_driver_sync_operation_id"
    t.index ["user_id"], name: "index_delivery_evidences_on_user_id"
    t.check_constraint "kind::text = ANY (ARRAY['photo'::character varying::text, 'signature'::character varying::text])", name: "evidence_valid_kind"
    t.check_constraint "sha256::text ~ '^[0-9a-f]{64}$'::text", name: "evidence_valid_digest"
  end

  create_table "delivery_items", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "visit_id", null: false
    t.bigint "product_id"
    t.string "description", null: false
    t.string "unit", null: false
    t.decimal "planned_quantity", precision: 12, scale: 3, null: false
    t.decimal "delivered_quantity", precision: 12, scale: 3
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "delivery_order_item_id"
    t.index ["company_id", "id"], name: "index_delivery_items_on_company_id_and_id", unique: true
    t.index ["company_id"], name: "index_delivery_items_on_company_id"
    t.index ["delivery_order_item_id"], name: "index_delivery_items_on_delivery_order_item_id", unique: true
    t.index ["product_id"], name: "index_delivery_items_on_product_id"
    t.index ["visit_id"], name: "index_delivery_items_on_visit_id"
    t.check_constraint "(unit::text <> ALL (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text])) OR planned_quantity = trunc(planned_quantity)", name: "delivery_items_integer_quantity"
    t.check_constraint "btrim(description::text) <> ''::text AND (unit::text = ANY (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text, 'kg'::character varying::text, 'g'::character varying::text, 'l'::character varying::text])) AND planned_quantity > 0::numeric", name: "delivery_items_valid_merchandise"
    t.check_constraint "delivered_quantity IS NULL OR (unit::text <> ALL (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text])) OR delivered_quantity = trunc(delivered_quantity)", name: "items_integer_delivered"
    t.check_constraint "delivered_quantity IS NULL OR delivered_quantity >= 0::numeric", name: "items_nonnegative_delivered"
    t.check_constraint "planned_quantity < 1000000000::numeric AND (delivered_quantity IS NULL OR delivered_quantity < 1000000000::numeric)", name: "items_finite_quantities"
  end

  create_table "delivery_order_items", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_order_id", null: false
    t.bigint "product_id"
    t.string "description", null: false
    t.decimal "quantity", precision: 12, scale: 3, null: false
    t.string "unit", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "id"], name: "index_delivery_order_items_on_company_id_and_id", unique: true
    t.index ["company_id", "product_id", "delivery_order_id"], name: "order_items_reporting_product"
    t.index ["company_id"], name: "index_delivery_order_items_on_company_id"
    t.index ["delivery_order_id"], name: "index_delivery_order_items_on_delivery_order_id"
    t.index ["product_id"], name: "index_delivery_order_items_on_product_id"
    t.check_constraint "(unit::text <> ALL (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text])) OR quantity = trunc(quantity)", name: "order_items_integer_quantity"
    t.check_constraint "\"position\" >= 0", name: "order_items_valid_position"
    t.check_constraint "btrim(description::text) <> ''::text AND (unit::text = ANY (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text, 'kg'::character varying::text, 'g'::character varying::text, 'l'::character varying::text])) AND quantity > 0::numeric AND quantity < 1000000000::numeric", name: "order_items_valid_merchandise"
  end

  create_table "delivery_orders", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "delivery_schedule_id"
    t.bigint "visit_id"
    t.date "scheduled_date", null: false
    t.time "preferred_time"
    t.time "window_start"
    t.time "window_end"
    t.string "customer_name", null: false
    t.string "customer_address", null: false
    t.string "status", default: "pending", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "rescheduled_from_id"
    t.integer "load_units", default: 1, null: false
    t.integer "service_minutes", default: 10, null: false
    t.bigint "driver_profile_id"
    t.string "import_key"
    t.string "operation_kind", default: "delivery", null: false
    t.string "time_preference", default: "none", null: false
    t.integer "package_count"
    t.bigint "recovery_incident_id"
    t.index ["company_id", "customer_id", "id"], name: "orders_tenant_customer_id", unique: true
    t.index ["company_id", "delivery_schedule_id", "scheduled_date"], name: "orders_unique_schedule_date", unique: true, where: "(delivery_schedule_id IS NOT NULL)"
    t.index ["company_id", "id"], name: "index_delivery_orders_on_company_id_and_id", unique: true
    t.index ["company_id", "import_key"], name: "index_delivery_orders_on_company_id_and_import_key", unique: true, where: "(import_key IS NOT NULL)"
    t.index ["company_id", "recovery_incident_id"], name: "delivery_orders_recovery_incident", where: "(recovery_incident_id IS NOT NULL)"
    t.index ["company_id", "scheduled_date", "customer_id"], name: "orders_reporting_date"
    t.index ["company_id", "scheduled_date", "status"], name: "idx_on_company_id_scheduled_date_status_b6fe95a943"
    t.index ["company_id"], name: "index_delivery_orders_on_company_id"
    t.index ["customer_id"], name: "index_delivery_orders_on_customer_id"
    t.index ["delivery_schedule_id"], name: "index_delivery_orders_on_delivery_schedule_id"
    t.index ["driver_profile_id"], name: "index_delivery_orders_on_driver_profile_id"
    t.index ["recovery_incident_id"], name: "index_delivery_orders_on_recovery_incident_id"
    t.index ["rescheduled_from_id"], name: "index_delivery_orders_on_rescheduled_from_id", unique: true
    t.index ["visit_id"], name: "index_delivery_orders_on_visit_id"
    t.check_constraint "btrim(customer_name::text) <> ''::text AND btrim(customer_address::text) <> ''::text", name: "orders_customer_snapshot"
    t.check_constraint "operation_kind::text = 'visit'::text AND load_units = 0 OR operation_kind::text = 'delivery'::text AND load_units >= 1 AND load_units <= 1000000", name: "orders_load_units"
    t.check_constraint "operation_kind::text = ANY (ARRAY['delivery'::character varying::text, 'visit'::character varying::text])", name: "orders_operation_kind"
    t.check_constraint "package_count IS NULL OR package_count >= 0", name: "orders_package_count_nonnegative"
    t.check_constraint "rescheduled_from_id IS NULL OR rescheduled_from_id <> id", name: "orders_no_self_reschedule"
    t.check_constraint "service_minutes >= 0 AND service_minutes <= 1440", name: "orders_service_minutes"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'completed'::character varying::text, 'needs_attention'::character varying::text, 'cancelled'::character varying::text])", name: "orders_valid_status"
    t.check_constraint "time_preference::text = ANY (ARRAY['none'::character varying::text, 'morning'::character varying::text, 'afternoon'::character varying::text, 'preferred'::character varying::text, 'window'::character varying::text])", name: "delivery_orders_time_preference"
    t.check_constraint "window_start IS NULL AND window_end IS NULL OR preferred_time IS NULL AND window_start IS NOT NULL AND window_end IS NOT NULL AND window_end > window_start", name: "orders_valid_times"
  end

  create_table "delivery_run_driver_changes", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_run_id", null: false
    t.bigint "user_id", null: false
    t.bigint "from_driver_id"
    t.bigint "to_driver_id", null: false
    t.integer "assignment_version", null: false
    t.string "reason", limit: 500, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_delivery_run_driver_changes_on_company_id"
    t.index ["delivery_run_id", "assignment_version"], name: "index_driver_changes_on_run_and_version", unique: true
    t.index ["delivery_run_id"], name: "index_delivery_run_driver_changes_on_delivery_run_id"
    t.index ["user_id"], name: "index_delivery_run_driver_changes_on_user_id"
  end

  create_table "delivery_run_vehicle_changes", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_run_id", null: false
    t.bigint "user_id", null: false
    t.bigint "from_vehicle_id"
    t.bigint "to_vehicle_id"
    t.integer "vehicle_version", null: false
    t.string "reason", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_delivery_run_vehicle_changes_on_company_id"
    t.index ["delivery_run_id", "vehicle_version"], name: "vehicle_changes_run_version", unique: true
    t.index ["delivery_run_id"], name: "index_delivery_run_vehicle_changes_on_delivery_run_id"
    t.index ["user_id"], name: "index_delivery_run_vehicle_changes_on_user_id"
  end

  create_table "delivery_runs", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "driver_id"
    t.date "scheduled_date", null: false
    t.string "name", null: false
    t.string "status", default: "draft", null: false
    t.string "generation_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "assignment_version", default: 0, null: false
    t.string "optimization_key"
    t.jsonb "optimization_data", default: {}, null: false
    t.string "vehicle_label"
    t.string "routing_origin", default: "company", null: false
    t.boolean "routing_return_to_depot"
    t.string "planning_departure"
    t.datetime "declared_started_at"
    t.datetime "start_received_at"
    t.datetime "declared_finished_at"
    t.datetime "finish_received_at"
    t.bigint "vehicle_id"
    t.integer "vehicle_version", default: 0, null: false
    t.bigint "weekly_route_template_id"
    t.boolean "weekly_route_auto", default: false, null: false
    t.text "weekly_route_warning"
    t.boolean "name_auto", default: false, null: false
    t.index ["company_id", "generation_key"], name: "index_delivery_runs_on_company_id_and_generation_key", unique: true, where: "(generation_key IS NOT NULL)"
    t.index ["company_id", "id"], name: "index_delivery_runs_on_company_id_and_id", unique: true
    t.index ["company_id", "optimization_key", "driver_id"], name: "runs_unique_optimization_vehicle", unique: true, where: "(optimization_key IS NOT NULL)"
    t.index ["company_id", "scheduled_date"], name: "index_delivery_runs_on_company_id_and_scheduled_date"
    t.index ["company_id"], name: "index_delivery_runs_on_company_id"
    t.index ["driver_id"], name: "index_delivery_runs_on_driver_id"
    t.index ["vehicle_id"], name: "index_delivery_runs_on_vehicle_id"
    t.index ["weekly_route_template_id"], name: "index_delivery_runs_on_weekly_route_template_id"
    t.check_constraint "assignment_version >= 0", name: "runs_assignment_version"
    t.check_constraint "planning_departure IS NULL OR planning_departure::text ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'::text", name: "run_planning_departure"
    t.check_constraint "routing_origin::text = ANY (ARRAY['company'::character varying::text, 'open'::character varying::text])", name: "run_routing_origin"
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying::text, 'assigned'::character varying::text, 'in_progress'::character varying::text, 'completed'::character varying::text, 'cancelled'::character varying::text])", name: "runs_valid_status"
    t.check_constraint "vehicle_version >= 0", name: "runs_vehicle_version"
  end

  create_table "delivery_schedule_exceptions", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_schedule_id", null: false
    t.date "scheduled_date", null: false
    t.string "reason", default: "omitted", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "delivery_schedule_id", "scheduled_date"], name: "schedule_exceptions_unique_date", unique: true
    t.index ["company_id"], name: "index_delivery_schedule_exceptions_on_company_id"
    t.index ["delivery_schedule_id"], name: "index_delivery_schedule_exceptions_on_delivery_schedule_id"
    t.check_constraint "reason::text = 'omitted'::text", name: "schedule_exceptions_reason"
  end

  create_table "delivery_schedule_items", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_schedule_id", null: false
    t.bigint "product_id"
    t.string "description", null: false
    t.decimal "quantity", precision: 12, scale: 3, null: false
    t.string "unit", null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_delivery_schedule_items_on_company_id"
    t.index ["delivery_schedule_id"], name: "index_delivery_schedule_items_on_delivery_schedule_id"
    t.index ["product_id"], name: "index_delivery_schedule_items_on_product_id"
    t.check_constraint "(unit::text <> ALL (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text])) OR quantity = trunc(quantity)", name: "delivery_schedule_items_integer_quantity"
    t.check_constraint "btrim(description::text) <> ''::text AND (unit::text = ANY (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text, 'kg'::character varying::text, 'g'::character varying::text, 'l'::character varying::text])) AND quantity > 0::numeric", name: "delivery_schedule_items_valid_merchandise"
    t.check_constraint "quantity < 1000000000::numeric AND \"position\" >= 0", name: "schedule_items_finite_quantity_position"
  end

  create_table "delivery_schedules", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.integer "weekday", null: false
    t.time "preferred_time"
    t.time "window_start"
    t.time "window_end"
    t.date "starts_on", null: false
    t.date "ends_on"
    t.boolean "active", default: true, null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "driver_profile_id"
    t.string "operation_kind", default: "pedido_semanal", null: false
    t.integer "visit_order"
    t.string "import_key"
    t.uuid "group_key"
    t.boolean "retired", default: false, null: false
    t.datetime "finished_at"
    t.string "time_preference", default: "none", null: false
    t.integer "package_count"
    t.index ["company_id", "active", "weekday"], name: "index_delivery_schedules_on_company_id_and_active_and_weekday"
    t.index ["company_id", "customer_id", "id"], name: "index_schedules_tenant_customer_id", unique: true
    t.index ["company_id", "group_key"], name: "schedules_group_key", where: "(group_key IS NOT NULL)"
    t.index ["company_id", "id"], name: "index_delivery_schedules_on_company_id_and_id", unique: true
    t.index ["company_id", "import_key"], name: "index_delivery_schedules_on_company_id_and_import_key", unique: true, where: "(import_key IS NOT NULL)"
    t.index ["company_id"], name: "index_delivery_schedules_on_company_id"
    t.index ["customer_id"], name: "index_delivery_schedules_on_customer_id"
    t.index ["driver_profile_id"], name: "index_delivery_schedules_on_driver_profile_id"
    t.check_constraint "ends_on IS NULL OR ends_on >= starts_on", name: "schedules_valid_dates"
    t.check_constraint "operation_kind::text = ANY (ARRAY['visita_semanal'::character varying::text, 'pedido_semanal'::character varying::text])", name: "schedule_operation_kind"
    t.check_constraint "package_count IS NULL OR package_count >= 0", name: "schedules_package_count_nonnegative"
    t.check_constraint "time_preference::text = ANY (ARRAY['none'::character varying::text, 'morning'::character varying::text, 'afternoon'::character varying::text, 'preferred'::character varying::text, 'window'::character varying::text])", name: "delivery_schedules_time_preference"
    t.check_constraint "visit_order IS NULL OR visit_order > 0", name: "schedule_visit_order"
    t.check_constraint "weekday >= 1 AND weekday <= 7", name: "schedules_valid_weekday"
    t.check_constraint "window_start IS NULL AND window_end IS NULL OR preferred_time IS NULL AND window_start IS NOT NULL AND window_end IS NOT NULL AND window_end > window_start", name: "schedules_valid_times"
  end

  create_table "delivery_status_events", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_run_id"
    t.bigint "visit_id"
    t.bigint "delivery_order_id"
    t.bigint "user_id"
    t.string "from_status"
    t.string "to_status", null: false
    t.string "source", null: false
    t.uuid "operation_id"
    t.datetime "occurred_at"
    t.datetime "client_occurred_at"
    t.datetime "created_at", null: false
    t.jsonb "context", default: {}, null: false
    t.index ["company_id", "delivery_order_id", "id"], name: "status_events_delivery_order_id"
    t.index ["company_id", "delivery_run_id", "id"], name: "status_events_delivery_run_id"
    t.index ["company_id", "visit_id", "id"], name: "status_events_visit_id"
    t.index ["company_id"], name: "index_delivery_status_events_on_company_id"
    t.check_constraint "num_nonnulls(delivery_run_id, visit_id, delivery_order_id) = 1", name: "status_events_one_subject"
    t.check_constraint "source::text = 'baseline'::text AND occurred_at IS NULL OR (source::text = ANY (ARRAY['system'::character varying::text, 'manager'::character varying::text, 'driver'::character varying::text, 'offline'::character varying::text])) AND occurred_at IS NOT NULL", name: "status_events_source"
  end

  create_table "driver_locations", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id", null: false
    t.decimal "latitude", precision: 10, scale: 7, null: false
    t.decimal "longitude", precision: 10, scale: 7, null: false
    t.decimal "accuracy", precision: 10, scale: 2, null: false
    t.datetime "captured_at", null: false
    t.boolean "sharing", default: true, null: false
    t.jsonb "eta_data", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_driver_locations_on_company_id"
    t.index ["user_id"], name: "index_driver_locations_on_user_id", unique: true
    t.check_constraint "latitude >= '-90'::integer::numeric AND latitude <= 90::numeric AND longitude >= '-180'::integer::numeric AND longitude <= 180::numeric AND accuracy >= 0::numeric AND accuracy < 100000000::numeric", name: "driver_location_coordinates"
  end

  create_table "driver_profile_link_events", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "driver_profile_id", null: false
    t.bigint "user_id", null: false
    t.bigint "actor_id", null: false
    t.datetime "created_at", null: false
    t.index ["actor_id"], name: "index_driver_profile_link_events_on_actor_id"
    t.index ["company_id", "driver_profile_id"], name: "driver_profile_link_events_profile_once", unique: true
    t.index ["company_id"], name: "index_driver_profile_link_events_on_company_id"
    t.index ["driver_profile_id"], name: "index_driver_profile_link_events_on_driver_profile_id"
    t.index ["user_id"], name: "index_driver_profile_link_events_on_user_id"
  end

  create_table "driver_profiles", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id"
    t.string "name", null: false
    t.string "name_key", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "id"], name: "index_driver_profiles_on_company_id_and_id", unique: true
    t.index ["company_id", "name_key"], name: "index_driver_profiles_on_company_id_and_name_key"
    t.index ["company_id", "user_id"], name: "index_driver_profiles_on_company_id_and_user_id", unique: true, where: "(user_id IS NOT NULL)"
    t.index ["company_id"], name: "index_driver_profiles_on_company_id"
    t.index ["user_id"], name: "index_driver_profiles_on_user_id"
  end

  create_table "driver_sync_operations", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id", null: false
    t.bigint "visit_id"
    t.uuid "operation_id", null: false
    t.jsonb "payload", null: false
    t.string "payload_digest", null: false
    t.string "status", null: false
    t.jsonb "result", default: {}, null: false
    t.datetime "recorded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "delivery_run_id"
    t.index ["company_id", "id"], name: "index_driver_sync_operations_on_company_id_and_id", unique: true
    t.index ["company_id", "status", "created_at"], name: "driver_sync_review_queue"
    t.index ["company_id", "user_id", "operation_id"], name: "driver_sync_unique_operation", unique: true
    t.index ["company_id"], name: "index_driver_sync_operations_on_company_id"
    t.index ["delivery_run_id"], name: "index_driver_sync_operations_on_delivery_run_id"
    t.index ["user_id"], name: "index_driver_sync_operations_on_user_id"
    t.check_constraint "(visit_id IS NOT NULL) <> (delivery_run_id IS NOT NULL)", name: "driver_operation_visit_or_run"
    t.check_constraint "status::text = ANY (ARRAY['synced'::character varying::text, 'conflict'::character varying::text, 'invalid'::character varying::text])", name: "driver_sync_valid_status"
  end

  create_table "driver_work_periods", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "driver_id", null: false
    t.integer "weekday", null: false
    t.integer "starts_at_minute", null: false
    t.integer "ends_at_minute", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "driver_id", "weekday"], name: "driver_work_period_company_driver_day", unique: true
    t.index ["company_id"], name: "index_driver_work_periods_on_company_id"
    t.index ["driver_id"], name: "index_driver_work_periods_on_driver_id"
    t.check_constraint "weekday >= 1 AND weekday <= 7 AND starts_at_minute >= 0 AND ends_at_minute <= 1440 AND ends_at_minute > starts_at_minute", name: "driver_work_period_valid"
  end

  create_table "geocoding_cache_entries", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "key", null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "key"], name: "index_geocoding_cache_entries_on_company_id_and_key", unique: true
    t.index ["company_id"], name: "index_geocoding_cache_entries_on_company_id"
    t.index ["expires_at"], name: "index_geocoding_cache_entries_on_expires_at"
  end

  create_table "geocoding_provider_states", force: :cascade do |t|
    t.string "provider", null: false
    t.datetime "available_at"
    t.date "quota_date"
    t.integer "requests", default: 0, null: false
    t.integer "error_count", default: 0, null: false
    t.bigint "tokens", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["provider"], name: "index_geocoding_provider_states_on_provider", unique: true
  end

  create_table "incident_causes", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "group", null: false
    t.string "name", limit: 64, null: false
    t.string "normalized_name", limit: 128, null: false
    t.string "priority", default: "normal", null: false
    t.boolean "comment_required", default: false, null: false
    t.boolean "active", default: true, null: false
    t.integer "position", null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "group", "normalized_name"], name: "incident_cause_unique_name", unique: true
    t.index ["company_id", "group", "position"], name: "incident_cause_order", unique: true
    t.index ["company_id", "id"], name: "index_incident_causes_on_company_id_and_id", unique: true
    t.index ["company_id"], name: "index_incident_causes_on_company_id"
    t.check_constraint "(\"group\"::text = ANY (ARRAY['visit'::character varying, 'goods'::character varying, 'route'::character varying]::text[])) AND (priority::text = ANY (ARRAY['normal'::character varying, 'urgent'::character varying]::text[])) AND \"position\" > 0", name: "incident_cause_valid_configuration"
  end

  create_table "incident_photos", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "incident_id", null: false
    t.bigint "user_id", null: false
    t.uuid "file_uuid", null: false
    t.string "sha256", null: false
    t.datetime "purged_at"
    t.datetime "created_at", null: false
    t.index ["company_id", "file_uuid"], name: "index_incident_photos_on_company_id_and_file_uuid", unique: true
    t.index ["company_id"], name: "index_incident_photos_on_company_id"
    t.index ["incident_id"], name: "index_incident_photos_on_incident_id"
    t.index ["user_id"], name: "index_incident_photos_on_user_id"
  end

  create_table "incidents", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "reporter_id"
    t.bigint "driver_id"
    t.bigint "assigned_to_id"
    t.bigint "delivery_run_id"
    t.bigint "visit_id"
    t.bigint "customer_id"
    t.string "source_key", null: false
    t.string "source", default: "manual", null: false
    t.string "kind", null: false
    t.string "priority", default: "normal", null: false
    t.string "status", default: "needs_decision", null: false
    t.text "description", null: false
    t.datetime "occurred_at"
    t.datetime "due_at"
    t.datetime "resolved_at"
    t.text "resolution"
    t.jsonb "context", default: {}, null: false
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "incident_cause_id"
    t.string "cause_name", limit: 64
    t.string "outcome"
    t.boolean "vehicle_blocked", default: false, null: false
    t.bigint "retry_delivery_run_id"
    t.bigint "parent_incident_id"
    t.decimal "location_latitude", precision: 10, scale: 7
    t.decimal "location_longitude", precision: 10, scale: 7
    t.decimal "location_accuracy", precision: 10, scale: 2
    t.datetime "location_captured_at"
    t.string "location_source"
    t.integer "pending_packages"
    t.index "company_id, COALESCE(occurred_at, created_at)", name: "incidents_reporting_time"
    t.index ["assigned_to_id"], name: "index_incidents_on_assigned_to_id"
    t.index ["company_id", "assigned_to_id", "due_at"], name: "index_incidents_on_company_id_and_assigned_to_id_and_due_at"
    t.index ["company_id", "driver_id", "occurred_at"], name: "index_incidents_on_company_id_and_driver_id_and_occurred_at"
    t.index ["company_id", "id"], name: "index_incidents_on_company_id_and_id", unique: true
    t.index ["company_id", "retry_delivery_run_id"], name: "incidents_one_retry_run", unique: true, where: "(retry_delivery_run_id IS NOT NULL)"
    t.index ["company_id", "source_key"], name: "index_incidents_on_company_id_and_source_key", unique: true
    t.index ["company_id", "status", "created_at"], name: "index_incidents_on_company_id_and_status_and_created_at"
    t.index ["company_id"], name: "index_incidents_on_company_id"
    t.index ["customer_id"], name: "index_incidents_on_customer_id"
    t.index ["delivery_run_id"], name: "index_incidents_on_delivery_run_id"
    t.index ["driver_id"], name: "index_incidents_on_driver_id"
    t.index ["incident_cause_id"], name: "index_incidents_on_incident_cause_id"
    t.index ["parent_incident_id"], name: "index_incidents_on_parent_incident_id"
    t.index ["reporter_id"], name: "index_incidents_on_reporter_id"
    t.index ["retry_delivery_run_id"], name: "index_incidents_on_retry_delivery_run_id"
    t.index ["visit_id"], name: "index_incidents_on_visit_id"
    t.check_constraint "(status::text <> ALL (ARRAY['resolved'::character varying::text, 'dismissed'::character varying::text])) OR resolution IS NOT NULL", name: "incidents_resolution_present"
    t.check_constraint "(status::text = ANY (ARRAY['open'::character varying::text, 'needs_decision'::character varying::text, 'follow_up'::character varying::text, 'resolved'::character varying::text, 'dismissed'::character varying::text])) AND (priority::text = ANY (ARRAY['low'::character varying::text, 'normal'::character varying::text, 'high'::character varying::text, 'urgent'::character varying::text])) AND (kind::text = ANY (ARRAY['closed'::character varying::text, 'absent'::character varying::text, 'rejected'::character varying::text, 'shortage'::character varying::text, 'damaged'::character varying::text, 'address'::character varying::text, 'vehicle'::character varying::text, 'other'::character varying::text])) AND (source::text = ANY (ARRAY['manual'::character varying::text, 'automatic'::character varying::text]))", name: "incidents_codes"
    t.check_constraint "(status::text = ANY (ARRAY['resolved'::character varying::text, 'dismissed'::character varying::text])) AND resolved_at IS NOT NULL AND length(btrim(resolution)) > 0 OR (status::text <> ALL (ARRAY['resolved'::character varying::text, 'dismissed'::character varying::text])) AND resolved_at IS NULL", name: "incident_resolution"
    t.check_constraint "location_latitude IS NULL AND location_longitude IS NULL AND location_accuracy IS NULL AND location_captured_at IS NULL AND location_source IS NULL OR location_latitude >= '-90'::integer::numeric AND location_latitude <= 90::numeric AND location_longitude >= '-180'::integer::numeric AND location_longitude <= 180::numeric AND location_accuracy >= 0::numeric AND location_captured_at IS NOT NULL AND location_source::text = 'driver_explicit'::text", name: "incidents_location_pair"
    t.check_constraint "outcome IS NULL OR (outcome::text = ANY (ARRAY['failed'::character varying, 'partial'::character varying, 'pending_notice'::character varying, 'route_problem'::character varying, 'automatic'::character varying]::text[]))", name: "incidents_valid_outcome"
    t.check_constraint "pending_packages IS NULL OR pending_packages >= 0", name: "incidents_pending_packages_nonnegative"
  end

  create_table "internal_notices", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id", null: false
    t.bigint "sender_id"
    t.bigint "incident_id"
    t.bigint "workflow_task_id"
    t.string "source_key", null: false
    t.string "title", null: false
    t.text "body", null: false
    t.datetime "read_at"
    t.datetime "acknowledged_at"
    t.datetime "created_at", null: false
    t.index ["company_id", "user_id", "read_at", "id"], name: "notices_inbox"
    t.index ["company_id", "user_id", "source_key"], name: "notices_deduplication", unique: true
    t.index ["company_id"], name: "index_internal_notices_on_company_id"
    t.index ["incident_id"], name: "index_internal_notices_on_incident_id"
    t.index ["sender_id"], name: "index_internal_notices_on_sender_id"
    t.index ["user_id"], name: "index_internal_notices_on_user_id"
    t.index ["workflow_task_id"], name: "index_internal_notices_on_workflow_task_id"
    t.check_constraint "acknowledged_at IS NULL OR read_at IS NOT NULL AND acknowledged_at >= read_at", name: "notices_acknowledgement"
  end

  create_table "manual_route_calculations", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_run_id", null: false
    t.string "state", default: "queued", null: false
    t.string "fingerprint", null: false
    t.string "dataset_identity"
    t.jsonb "result", default: {}, null: false
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_manual_route_calculations_on_company_id"
    t.index ["delivery_run_id"], name: "index_manual_route_calculations_on_delivery_run_id", unique: true
    t.check_constraint "state::text = ANY (ARRAY['queued'::character varying::text, 'processing'::character varying::text, 'ready'::character varying::text, 'failed'::character varying::text])", name: "manual_route_calculation_state"
  end

  create_table "operation_import_groups", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "operation_import_id", null: false
    t.string "group_key", null: false
    t.string "state", default: "pending", null: false
    t.jsonb "data", default: {}, null: false
    t.jsonb "issues", default: [], null: false
    t.jsonb "decisions", default: {}, null: false
    t.bigint "customer_id"
    t.bigint "driver_profile_id"
    t.integer "row_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "content_digest"
    t.index ["company_id", "id"], name: "index_operation_import_groups_on_company_id_and_id", unique: true
    t.index ["company_id", "state"], name: "index_operation_import_groups_on_company_id_and_state"
    t.index ["company_id"], name: "index_operation_import_groups_on_company_id"
    t.index ["customer_id"], name: "index_operation_import_groups_on_customer_id"
    t.index ["driver_profile_id"], name: "index_operation_import_groups_on_driver_profile_id"
    t.index ["operation_import_id", "group_key"], name: "operation_groups_unique_key", unique: true
    t.index ["operation_import_id"], name: "index_operation_import_groups_on_operation_import_id"
    t.check_constraint "content_digest IS NULL OR content_digest::text ~ '^[0-9a-f]{64}$'::text", name: "operation_groups_content_digest"
  end

  create_table "operation_import_rows", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "operation_import_id", null: false
    t.bigint "operation_import_group_id"
    t.integer "number", null: false
    t.jsonb "original", default: {}, null: false
    t.jsonb "data", default: {}, null: false
    t.jsonb "issues", default: [], null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "operation_import_id, ((data ->> 'customer_key'::text)), ((data ->> 'address_identity_key'::text))", name: "operation_rows_customer_identity"
    t.index "operation_import_id, ((data ->> 'group_key'::text))", name: "operation_rows_pending_group_key", where: "(operation_import_group_id IS NULL)"
    t.index ["company_id"], name: "index_operation_import_rows_on_company_id"
    t.index ["operation_import_group_id", "id"], name: "operation_rows_group"
    t.index ["operation_import_group_id"], name: "index_operation_import_rows_on_operation_import_group_id"
    t.index ["operation_import_id", "number"], name: "operation_rows_source_number", unique: true
    t.index ["operation_import_id"], name: "index_operation_import_rows_on_operation_import_id"
  end

  create_table "operation_imports", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "initiated_by_id"
    t.string "state", default: "reading", null: false
    t.string "sha256", null: false
    t.integer "total_rows", default: 0, null: false
    t.integer "processed_rows", default: 0, null: false
    t.integer "imported_groups", default: 0, null: false
    t.text "last_error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "id"], name: "index_operation_imports_on_company_id_and_id", unique: true
    t.index ["company_id", "sha256"], name: "index_operation_imports_on_company_id_and_sha256"
    t.index ["company_id", "sha256"], name: "operation_imports_active_file", unique: true, where: "((state)::text <> 'failed'::text)"
    t.index ["company_id"], name: "index_operation_imports_on_company_id"
    t.index ["initiated_by_id"], name: "index_operation_imports_on_initiated_by_id"
  end

  create_table "platform_admins", force: :cascade do |t|
    t.string "name", null: false
    t.string "email_address", null: false
    t.string "password_digest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email_address"], name: "index_platform_admins_on_email_address", unique: true
  end

  create_table "platform_prospect_activities", force: :cascade do |t|
    t.bigint "platform_prospect_id", null: false
    t.bigint "platform_admin_id", null: false
    t.string "kind", null: false
    t.text "description", null: false
    t.text "result"
    t.datetime "occurred_at", null: false
    t.string "from_status"
    t.string "to_status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kind", "occurred_at"], name: "index_platform_prospect_activities_on_kind_and_occurred_at"
    t.index ["platform_admin_id"], name: "index_platform_prospect_activities_on_platform_admin_id"
    t.index ["platform_prospect_id", "occurred_at"], name: "idx_on_platform_prospect_id_occurred_at_b9fdaef54b"
    t.index ["platform_prospect_id"], name: "index_platform_prospect_activities_on_platform_prospect_id"
  end

  create_table "platform_prospect_import_rows", force: :cascade do |t|
    t.bigint "platform_prospect_import_id", null: false
    t.bigint "platform_prospect_id"
    t.integer "number", null: false
    t.jsonb "cells", default: [], null: false
    t.jsonb "data", default: {}, null: false
    t.string "state", default: "pending", null: false
    t.text "issue"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["platform_prospect_id"], name: "index_platform_prospect_import_rows_on_platform_prospect_id"
    t.index ["platform_prospect_import_id", "number"], name: "index_platform_crm_import_rows_on_number", unique: true
    t.index ["platform_prospect_import_id"], name: "index_platform_crm_import_rows_on_import_id"
  end

  create_table "platform_prospect_imports", force: :cascade do |t|
    t.bigint "platform_admin_id", null: false
    t.string "filename", null: false
    t.string "state", null: false
    t.string "sha256", null: false
    t.jsonb "headers", default: [], null: false
    t.jsonb "mapping", default: {}, null: false
    t.jsonb "summary", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["platform_admin_id"], name: "index_platform_prospect_imports_on_platform_admin_id"
    t.index ["sha256"], name: "index_platform_prospect_imports_on_sha256", unique: true
  end

  create_table "platform_prospects", force: :cascade do |t|
    t.string "name", null: false
    t.string "legal_name"
    t.string "cuit"
    t.string "website"
    t.string "industry"
    t.string "province"
    t.string "locality"
    t.string "address"
    t.string "instagram"
    t.string "linkedin"
    t.string "contact_name"
    t.string "contact_role"
    t.string "email"
    t.string "phone"
    t.string "whatsapp"
    t.string "preferred_channel"
    t.integer "vehicle_count"
    t.integer "daily_deliveries"
    t.integer "admin_count"
    t.integer "driver_count"
    t.integer "planning_minutes"
    t.string "fleet_type"
    t.string "current_software"
    t.string "planning_method"
    t.string "delivery_control_method"
    t.string "recurrence_frequency"
    t.boolean "uses_excel"
    t.boolean "uses_whatsapp"
    t.boolean "uses_paper"
    t.boolean "recurring_deliveries"
    t.boolean "interested_in_demo"
    t.text "operational_problems"
    t.string "source"
    t.string "source_url"
    t.string "verification_status"
    t.string "next_action"
    t.string "currency"
    t.string "priority", default: "normal", null: false
    t.string "status", default: "new", null: false
    t.text "public_evidence"
    t.text "loss_reason"
    t.text "notes"
    t.text "declared_fleet_text"
    t.date "verified_on"
    t.date "first_contact_on"
    t.date "demo_on"
    t.date "pilot_started_on"
    t.datetime "last_contact_at"
    t.datetime "last_interaction_at"
    t.datetime "next_action_at"
    t.decimal "proposed_monthly_price", precision: 12, scale: 2
    t.string "public_email"
    t.string "public_email_source"
    t.string "contact_permission"
    t.string "permission_source"
    t.string "communication_preferences"
    t.date "public_email_verified_on"
    t.date "permission_on"
    t.date "unsubscribed_on"
    t.boolean "do_not_contact", default: false, null: false
    t.integer "bounced_emails", default: 0, null: false
    t.string "unsubscribe_reason"
    t.boolean "archived", default: false, null: false
    t.bigint "company_id"
    t.boolean "confirmed_sale", default: false, null: false
    t.string "normalized_name", null: false
    t.string "corporate_domain"
    t.integer "score", default: 0, null: false
    t.integer "known_criteria", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "contracted_monthly_price", precision: 12, scale: 2
    t.string "contracted_currency"
    t.date "contracted_on"
    t.date "cancelled_on"
    t.text "cancellation_reason"
    t.index ["archived", "score"], name: "index_platform_prospects_on_archived_and_score"
    t.index ["company_id"], name: "index_platform_prospects_on_company_id", unique: true
    t.index ["corporate_domain"], name: "index_platform_prospects_on_corporate_domain"
    t.index ["cuit"], name: "index_platform_prospects_on_cuit", unique: true, where: "((cuit IS NOT NULL) AND ((cuit)::text <> ''::text))"
    t.index ["email"], name: "index_platform_prospects_on_email"
    t.index ["normalized_name", "locality"], name: "index_platform_prospects_on_normalized_name_and_locality"
    t.index ["phone"], name: "index_platform_prospects_on_phone"
    t.index ["status", "next_action_at"], name: "index_platform_prospects_on_status_and_next_action_at"
  end

  create_table "platform_sessions", force: :cascade do |t|
    t.bigint "platform_admin_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["platform_admin_id"], name: "index_platform_sessions_on_platform_admin_id"
  end

  create_table "product_imports", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.jsonb "headers", default: [], null: false
    t.jsonb "rows", default: [], null: false
    t.jsonb "mapping", default: {}, null: false
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_product_imports_on_company_id"
  end

  create_table "products", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "sku"
    t.string "name", null: false
    t.string "unit", null: false
    t.decimal "package_content_quantity", precision: 12, scale: 3
    t.string "package_content_unit"
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "name_key"
    t.index ["company_id", "active", "name"], name: "index_products_on_company_id_and_active_and_name"
    t.index ["company_id", "id"], name: "index_products_on_company_id_and_id", unique: true
    t.index ["company_id", "name_key"], name: "index_products_on_company_id_and_name_key"
    t.index ["company_id", "sku"], name: "index_products_on_company_id_and_sku", unique: true, where: "(sku IS NOT NULL)"
    t.index ["company_id"], name: "index_products_on_company_id"
    t.check_constraint "btrim(name::text) <> ''::text", name: "products_nonblank_name"
    t.check_constraint "package_content_quantity IS NULL AND package_content_unit IS NULL OR package_content_quantity IS NOT NULL AND package_content_quantity > 0::numeric AND package_content_quantity < 1000000000::numeric AND package_content_unit IS NOT NULL AND (package_content_unit::text = ANY (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text, 'kg'::character varying::text, 'g'::character varying::text, 'l'::character varying::text]))", name: "products_valid_package"
    t.check_constraint "package_content_unit IS NULL OR (package_content_unit::text <> ALL (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text])) OR package_content_quantity = trunc(package_content_quantity)", name: "products_integer_package"
    t.check_constraint "sku IS NULL OR btrim(sku::text) <> ''::text", name: "products_nonblank_sku"
    t.check_constraint "unit::text = ANY (ARRAY['unit'::character varying::text, 'pack'::character varying::text, 'bag'::character varying::text, 'box'::character varying::text, 'kg'::character varying::text, 'g'::character varying::text, 'l'::character varying::text])", name: "products_valid_unit"
  end

  create_table "recurring_preparation_requests", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.date "scheduled_date", null: false
    t.uuid "token", null: false
    t.datetime "enqueued_at", null: false
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "scheduled_date"], name: "recurring_preparation_company_date", unique: true
    t.index ["company_id"], name: "index_recurring_preparation_requests_on_company_id"
  end

  create_table "route_optimization_proposals", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_run_id", null: false
    t.bigint "requested_by_id", null: false
    t.bigint "applied_by_id"
    t.string "status", default: "queued", null: false
    t.string "fingerprint", null: false
    t.string "request_key", null: false
    t.jsonb "settings", default: {}, null: false
    t.jsonb "result", default: {}, null: false
    t.text "error_message"
    t.datetime "expires_at", null: false
    t.datetime "applied_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "auto_publish", default: false, null: false
    t.index ["applied_by_id"], name: "index_route_optimization_proposals_on_applied_by_id"
    t.index ["company_id", "delivery_run_id", "created_at"], name: "route_proposals_history"
    t.index ["company_id", "delivery_run_id", "request_key"], name: "unique_active_route_proposal", unique: true, where: "((status)::text = ANY (ARRAY[('queued'::character varying)::text, ('processing'::character varying)::text, ('ready'::character varying)::text]))"
    t.index ["company_id"], name: "index_route_optimization_proposals_on_company_id"
    t.index ["delivery_run_id"], name: "index_route_optimization_proposals_on_delivery_run_id"
    t.index ["id", "company_id"], name: "index_route_optimization_proposals_on_id_and_company_id", unique: true
    t.index ["requested_by_id"], name: "index_route_optimization_proposals_on_requested_by_id"
    t.check_constraint "status::text = ANY (ARRAY['queued'::character varying::text, 'processing'::character varying::text, 'ready'::character varying::text, 'failed'::character varying::text, 'applied'::character varying::text, 'discarded'::character varying::text, 'expired'::character varying::text])", name: "route_proposal_status"
  end

  create_table "route_publications", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_run_id", null: false
    t.bigint "requested_by_id", null: false
    t.bigint "proposal_id"
    t.string "state", default: "pending", null: false
    t.string "input_key"
    t.jsonb "settings", default: {}, null: false
    t.text "error_message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "state", "updated_at"], name: "pending_route_publications"
    t.index ["company_id"], name: "index_route_publications_on_company_id"
    t.index ["delivery_run_id"], name: "index_route_publications_on_delivery_run_id", unique: true
    t.index ["proposal_id"], name: "index_route_publications_on_proposal_id"
    t.index ["requested_by_id"], name: "index_route_publications_on_requested_by_id"
    t.check_constraint "state::text = ANY (ARRAY['pending'::character varying::text, 'ready'::character varying::text, 'failed'::character varying::text, 'manual'::character varying::text])", name: "route_publication_state"
  end

  create_table "routing_cache_entries", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "kind", null: false
    t.string "input_digest", null: false
    t.jsonb "data", null: false
    t.datetime "last_used_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "kind", "input_digest"], name: "unique_routing_cache_entry", unique: true
    t.index ["company_id"], name: "index_routing_cache_entries_on_company_id"
    t.index ["last_used_at"], name: "index_routing_cache_entries_on_last_used_at"
    t.check_constraint "kind::text = ANY (ARRAY['matrix'::character varying::text, 'solution'::character varying::text, 'geometry'::character varying::text])", name: "routing_cache_kind"
  end

  create_table "sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "solid_queue_batch_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "batch_id", null: false
    t.datetime "created_at", null: false
    t.index ["batch_id"], name: "index_solid_queue_batch_executions_on_batch_id"
    t.index ["job_id"], name: "index_solid_queue_batch_executions_on_job_id", unique: true
  end

  create_table "solid_queue_batches", force: :cascade do |t|
    t.string "active_job_batch_id"
    t.string "description"
    t.text "on_finish"
    t.text "on_success"
    t.text "on_failure"
    t.text "metadata"
    t.integer "total_jobs", default: 0, null: false
    t.integer "completed_jobs", default: 0, null: false
    t.integer "failed_jobs", default: 0, null: false
    t.datetime "enqueued_at"
    t.datetime "finished_at"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_batch_id"], name: "index_solid_queue_batches_on_active_job_batch_id", unique: true
    t.index ["finished_at"], name: "index_solid_queue_batches_on_finished_at"
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "batch_id"
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["batch_id"], name: "index_solid_queue_jobs_on_batch_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "name", null: false
    t.string "role", default: "administrator", null: false
    t.string "email_address"
    t.string "password_digest"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "phone"
    t.string "status", default: "active", null: false
    t.boolean "location_sharing_enabled", default: false, null: false
    t.uuid "location_consent_id"
    t.bigint "location_consent_version", default: 0, null: false
    t.datetime "location_activated_at"
    t.datetime "location_deactivated_at"
    t.string "display_color", limit: 7
    t.bigint "usual_vehicle_id"
    t.boolean "work_schedule_configured", default: false, null: false
    t.datetime "last_work_sync_at"
    t.index ["company_id", "id"], name: "index_users_on_company_id_and_id", unique: true
    t.index ["company_id", "role", "status"], name: "index_users_on_company_id_and_role_and_status"
    t.index ["company_id", "usual_vehicle_id"], name: "users_company_usual_vehicle"
    t.index ["company_id"], name: "index_users_on_company_id"
    t.index ["email_address"], name: "index_users_on_email_address", unique: true
    t.check_constraint "location_consent_version >= 0 AND (NOT location_sharing_enabled OR location_consent_id IS NOT NULL AND location_activated_at IS NOT NULL)", name: "users_location_consent"
    t.check_constraint "role::text = ANY (ARRAY['administrator'::character varying::text, 'supervisor'::character varying::text, 'driver'::character varying::text])", name: "users_valid_role"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'inactive'::character varying::text])", name: "users_valid_status"
  end

  create_table "vehicle_unavailabilities", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "vehicle_id", null: false
    t.date "on_date", null: false
    t.string "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "vehicle_id", "on_date"], name: "vehicle_unavailability_unique", unique: true
    t.index ["company_id"], name: "index_vehicle_unavailabilities_on_company_id"
    t.index ["vehicle_id"], name: "index_vehicle_unavailabilities_on_vehicle_id"
  end

  create_table "vehicles", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "name", null: false
    t.string "license_plate"
    t.string "kind", default: "van", null: false
    t.string "status", default: "active", null: false
    t.decimal "capacity_quantity", precision: 12, scale: 3
    t.string "capacity_unit"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "package_capacity"
    t.integer "mileage_km"
    t.string "notes", limit: 180
    t.index "company_id, regexp_replace(upper((license_plate)::text), '[^A-Z0-9]'::text, ''::text, 'g'::text)", name: "vehicles_normalized_plate_unique", unique: true, where: "(license_plate IS NOT NULL)"
    t.index ["company_id", "id"], name: "index_vehicles_on_company_id_and_id", unique: true
    t.index ["company_id"], name: "index_vehicles_on_company_id"
    t.check_constraint "capacity_quantity IS NULL AND capacity_unit IS NULL OR capacity_quantity > 0::numeric AND capacity_unit IS NOT NULL AND btrim(capacity_unit::text) <> ''::text", name: "vehicles_capacity_with_unit"
    t.check_constraint "kind::text = ANY (ARRAY['utility'::character varying::text, 'van'::character varying::text, 'truck'::character varying::text, 'car'::character varying::text, 'motorcycle'::character varying::text])", name: "vehicles_valid_kind"
    t.check_constraint "mileage_km IS NULL OR mileage_km >= 0", name: "vehicles_mileage_nonnegative"
    t.check_constraint "package_capacity IS NULL OR package_capacity > 0", name: "vehicles_package_capacity_positive"
    t.check_constraint "status::text = ANY (ARRAY['active'::character varying::text, 'shop'::character varying::text, 'inactive'::character varying::text])", name: "vehicles_valid_status"
  end

  create_table "visits", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_run_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "delivery_schedule_id"
    t.integer "position", default: 0, null: false
    t.string "status", default: "pending", null: false
    t.string "customer_name", null: false
    t.string "customer_address", null: false
    t.text "notes"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "confirmed_by_id"
    t.datetime "confirmed_at"
    t.integer "receipt_version", default: 0, null: false
    t.datetime "recorded_at"
    t.decimal "recorded_latitude", precision: 10, scale: 7
    t.decimal "recorded_longitude", precision: 10, scale: 7
    t.decimal "location_accuracy", precision: 10, scale: 2
    t.datetime "location_captured_at"
    t.string "failure_reason"
    t.string "receiver_name"
    t.datetime "arrived_at"
    t.datetime "unloading_started_at"
    t.datetime "unloading_finished_at"
    t.string "recorded_at_source"
    t.index ["company_id", "confirmed_by_id", "confirmed_at"], name: "visits_confirmation_history"
    t.index ["company_id", "customer_id", "id"], name: "visits_tenant_customer_id", unique: true
    t.index ["company_id", "id"], name: "index_visits_on_company_id_and_id", unique: true
    t.index ["company_id"], name: "index_visits_on_company_id"
    t.index ["customer_id"], name: "index_visits_on_customer_id"
    t.index ["delivery_run_id", "delivery_schedule_id"], name: "index_visits_on_delivery_run_id_and_delivery_schedule_id", unique: true, where: "(delivery_schedule_id IS NOT NULL)"
    t.index ["delivery_run_id", "position"], name: "index_visits_on_delivery_run_id_and_position"
    t.index ["delivery_run_id"], name: "index_visits_on_delivery_run_id"
    t.index ["delivery_schedule_id"], name: "index_visits_on_delivery_schedule_id"
    t.check_constraint "(unloading_started_at IS NULL OR arrived_at IS NOT NULL AND unloading_started_at >= arrived_at) AND (unloading_finished_at IS NULL OR unloading_started_at IS NOT NULL AND unloading_finished_at >= unloading_started_at)", name: "visits_timing_order"
    t.check_constraint "\"position\" >= 0", name: "visits_nonnegative_position"
    t.check_constraint "confirmed_by_id IS NULL AND confirmed_at IS NULL OR confirmed_by_id IS NOT NULL AND confirmed_at IS NOT NULL AND status::text <> 'pending'::text", name: "visits_confirmation_pair"
    t.check_constraint "failure_reason IS NULL OR (failure_reason::text = ANY (ARRAY['shortage'::character varying::text, 'damaged'::character varying::text, 'customer_request'::character varying::text, 'absent'::character varying::text, 'closed'::character varying::text, 'rejected'::character varying::text, 'other'::character varying::text]))", name: "visits_failure_reason"
    t.check_constraint "receipt_version = ANY (ARRAY[0, 1])", name: "visits_receipt_version"
    t.check_constraint "recorded_at_source IS NULL OR (recorded_at_source::text = ANY (ARRAY['device'::character varying::text, 'server'::character varying::text])) AND recorded_at IS NOT NULL", name: "visits_recorded_clock_source"
    t.check_constraint "recorded_latitude IS NULL AND recorded_longitude IS NULL AND location_accuracy IS NULL AND location_captured_at IS NULL OR recorded_latitude IS NOT NULL AND recorded_longitude IS NOT NULL AND recorded_latitude >= '-90'::integer::numeric AND recorded_latitude <= 90::numeric AND recorded_longitude >= '-180'::integer::numeric AND recorded_longitude <= 180::numeric AND location_accuracy IS NOT NULL AND location_accuracy >= 0::numeric AND location_captured_at IS NOT NULL", name: "visits_receipt_location"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'completed'::character varying::text, 'not_attended'::character varying::text, 'closed'::character varying::text, 'rescheduled'::character varying::text, 'rejected'::character varying::text])", name: "visits_valid_status"
  end

  create_table "weekly_route_exceptions", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.uuid "series_key", null: false
    t.date "scheduled_date", null: false
    t.string "kind", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "series_key", "scheduled_date"], name: "weekly_route_exception_unique", unique: true
    t.check_constraint "kind::text = ANY (ARRAY['skip'::character varying::text, 'stop'::character varying::text])", name: "weekly_route_exception_kind"
  end

  create_table "weekly_route_members", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "weekly_route_template_id", null: false
    t.bigint "delivery_schedule_id", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "weekly_route_template_id", "delivery_schedule_id"], name: "weekly_route_member_unique", unique: true
    t.index ["company_id", "weekly_route_template_id", "position"], name: "weekly_route_member_order"
    t.check_constraint "\"position\" > 0", name: "weekly_route_member_position"
  end

  create_table "weekly_route_templates", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.uuid "series_key", null: false
    t.integer "weekday", null: false
    t.date "effective_from", null: false
    t.date "effective_until"
    t.bigint "driver_id"
    t.bigint "vehicle_id"
    t.string "name", null: false
    t.string "planning_departure", null: false
    t.string "routing_origin", null: false
    t.boolean "routing_return_to_depot", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "name_auto", default: false, null: false
    t.index ["company_id", "id"], name: "index_weekly_route_templates_on_company_id_and_id", unique: true
    t.index ["company_id", "series_key", "effective_from"], name: "weekly_route_versions_unique", unique: true
    t.index ["company_id", "weekday", "effective_from"], name: "weekly_routes_for_date"
    t.check_constraint "effective_until IS NULL OR effective_until >= effective_from", name: "weekly_route_dates"
    t.check_constraint "planning_departure::text ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'::text", name: "weekly_route_departure"
    t.check_constraint "routing_origin::text = ANY (ARRAY['company'::character varying::text, 'open'::character varying::text])", name: "weekly_route_origin"
    t.check_constraint "weekday >= 1 AND weekday <= 7", name: "weekly_route_weekday"
  end

  create_table "workflow_commands", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id", null: false
    t.uuid "operation_id", null: false
    t.string "payload_digest", null: false
    t.jsonb "result", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["company_id", "operation_id"], name: "index_workflow_commands_on_company_id_and_operation_id", unique: true
    t.index ["company_id"], name: "index_workflow_commands_on_company_id"
    t.index ["user_id"], name: "index_workflow_commands_on_user_id"
  end

  create_table "workflow_events", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id"
    t.bigint "incident_id"
    t.bigint "workflow_task_id"
    t.string "action", null: false
    t.text "message"
    t.jsonb "changeset", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["company_id", "id"], name: "workflow_events_company_revision"
    t.index ["company_id"], name: "index_workflow_events_on_company_id"
    t.index ["incident_id"], name: "index_workflow_events_on_incident_id"
    t.index ["user_id"], name: "index_workflow_events_on_user_id"
    t.index ["workflow_task_id"], name: "index_workflow_events_on_workflow_task_id"
    t.check_constraint "num_nonnulls(incident_id, workflow_task_id) = 1", name: "workflow_event_subject"
  end

  create_table "workflow_tasks", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "creator_id"
    t.bigint "assignee_id"
    t.bigint "customer_id"
    t.bigint "visit_id"
    t.bigint "delivery_run_id"
    t.bigint "delivery_order_id"
    t.bigint "incident_id"
    t.string "source_key", null: false
    t.string "title", null: false
    t.text "description"
    t.string "category", null: false
    t.string "priority", default: "normal", null: false
    t.string "status", default: "pending", null: false
    t.datetime "due_at"
    t.datetime "closed_at"
    t.text "result"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["assignee_id"], name: "index_workflow_tasks_on_assignee_id"
    t.index ["company_id", "assignee_id", "status", "due_at"], name: "tasks_inbox"
    t.index ["company_id", "category", "status"], name: "index_workflow_tasks_on_company_id_and_category_and_status"
    t.index ["company_id", "id"], name: "index_workflow_tasks_on_company_id_and_id", unique: true
    t.index ["company_id", "source_key"], name: "index_workflow_tasks_on_company_id_and_source_key", unique: true
    t.index ["company_id"], name: "index_workflow_tasks_on_company_id"
    t.index ["creator_id"], name: "index_workflow_tasks_on_creator_id"
    t.index ["customer_id"], name: "index_workflow_tasks_on_customer_id"
    t.index ["delivery_order_id"], name: "index_workflow_tasks_on_delivery_order_id"
    t.index ["delivery_run_id"], name: "index_workflow_tasks_on_delivery_run_id"
    t.index ["incident_id"], name: "index_workflow_tasks_on_incident_id"
    t.index ["visit_id"], name: "index_workflow_tasks_on_visit_id"
    t.check_constraint "(category::text = ANY (ARRAY['operational'::character varying::text, 'administrative'::character varying::text])) AND (priority::text = ANY (ARRAY['low'::character varying::text, 'normal'::character varying::text, 'high'::character varying::text, 'urgent'::character varying::text])) AND (status::text = ANY (ARRAY['pending'::character varying::text, 'in_progress'::character varying::text, 'completed'::character varying::text, 'cancelled'::character varying::text]))", name: "tasks_codes"
    t.check_constraint "(status::text = ANY (ARRAY['completed'::character varying::text, 'cancelled'::character varying::text])) AND closed_at IS NOT NULL AND result IS NOT NULL AND length(btrim(result)) > 0 OR (status::text = ANY (ARRAY['pending'::character varying::text, 'in_progress'::character varying::text])) AND closed_at IS NULL", name: "tasks_closure"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "companies", "users", column: "primary_administrator_id"
  add_foreign_key "companies", "users", column: ["id", "primary_administrator_id"], primary_key: ["company_id", "id"], name: "companies_primary_admin_tenant"
  add_foreign_key "customer_import_rows", "companies"
  add_foreign_key "customer_import_rows", "customer_imports", column: ["company_id", "customer_import_id"], primary_key: ["company_id", "id"], name: "customer_import_row_tenant"
  add_foreign_key "customer_import_rows", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "customer_import_row_customer_tenant"
  add_foreign_key "customer_imports", "companies"
  add_foreign_key "customer_imports", "users", column: "initiated_by_id"
  add_foreign_key "customer_imports", "users", column: ["company_id", "initiated_by_id"], primary_key: ["company_id", "id"], name: "customer_import_initiator_tenant"
  add_foreign_key "customers", "companies"
  add_foreign_key "delivery_dispatch_changes", "companies"
  add_foreign_key "delivery_dispatch_changes", "delivery_orders", column: ["company_id", "delivery_order_id"], primary_key: ["company_id", "id"]
  add_foreign_key "delivery_dispatch_changes", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"]
  add_foreign_key "delivery_evidences", "companies"
  add_foreign_key "delivery_evidences", "driver_sync_operations", column: ["company_id", "driver_sync_operation_id"], primary_key: ["company_id", "id"], name: "evidence_operation_tenant"
  add_foreign_key "delivery_evidences", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "evidence_user_tenant"
  add_foreign_key "delivery_items", "companies"
  add_foreign_key "delivery_items", "delivery_order_items", column: ["company_id", "delivery_order_item_id"], primary_key: ["company_id", "id"], name: "fk_delivery_items_delivery_order_item_id_tenant"
  add_foreign_key "delivery_items", "products"
  add_foreign_key "delivery_items", "products", column: ["company_id", "product_id"], primary_key: ["company_id", "id"], name: "fk_delivery_items_product_id_tenant"
  add_foreign_key "delivery_items", "visits"
  add_foreign_key "delivery_items", "visits", column: ["company_id", "visit_id"], primary_key: ["company_id", "id"], name: "fk_delivery_items_visit_id_tenant"
  add_foreign_key "delivery_order_items", "companies"
  add_foreign_key "delivery_order_items", "delivery_orders", column: ["company_id", "delivery_order_id"], primary_key: ["company_id", "id"], name: "fk_delivery_order_items_delivery_order_id_tenant"
  add_foreign_key "delivery_order_items", "products", column: ["company_id", "product_id"], primary_key: ["company_id", "id"], name: "fk_delivery_order_items_product_id_tenant"
  add_foreign_key "delivery_orders", "companies"
  add_foreign_key "delivery_orders", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "fk_delivery_orders_customer_id_tenant"
  add_foreign_key "delivery_orders", "delivery_orders", column: ["company_id", "customer_id", "rescheduled_from_id"], primary_key: ["company_id", "customer_id", "id"], name: "orders_reschedule_customer_tenant"
  add_foreign_key "delivery_orders", "delivery_schedules", column: ["company_id", "customer_id", "delivery_schedule_id"], primary_key: ["company_id", "customer_id", "id"], name: "orders_schedule_customer_tenant"
  add_foreign_key "delivery_orders", "driver_profiles"
  add_foreign_key "delivery_orders", "driver_profiles", column: ["company_id", "driver_profile_id"], primary_key: ["company_id", "id"], name: "orders_driver_profile_tenant"
  add_foreign_key "delivery_orders", "incidents", column: ["company_id", "recovery_incident_id"], primary_key: ["company_id", "id"], name: "delivery_orders_tenant_recovery_incident"
  add_foreign_key "delivery_orders", "visits", column: ["company_id", "customer_id", "visit_id"], primary_key: ["company_id", "customer_id", "id"], name: "orders_visit_customer_tenant"
  add_foreign_key "delivery_run_driver_changes", "companies"
  add_foreign_key "delivery_run_driver_changes", "delivery_runs"
  add_foreign_key "delivery_run_driver_changes", "delivery_runs", column: ["company_id", "delivery_run_id"], primary_key: ["company_id", "id"], name: "driver_changes_run_tenant"
  add_foreign_key "delivery_run_driver_changes", "users"
  add_foreign_key "delivery_run_driver_changes", "users", column: "from_driver_id"
  add_foreign_key "delivery_run_driver_changes", "users", column: "to_driver_id"
  add_foreign_key "delivery_run_driver_changes", "users", column: ["company_id", "from_driver_id"], primary_key: ["company_id", "id"], name: "driver_changes_from_driver_tenant"
  add_foreign_key "delivery_run_driver_changes", "users", column: ["company_id", "to_driver_id"], primary_key: ["company_id", "id"], name: "driver_changes_to_driver_tenant"
  add_foreign_key "delivery_run_driver_changes", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "driver_changes_actor_tenant"
  add_foreign_key "delivery_run_vehicle_changes", "companies"
  add_foreign_key "delivery_run_vehicle_changes", "delivery_runs"
  add_foreign_key "delivery_run_vehicle_changes", "delivery_runs", column: ["company_id", "delivery_run_id"], primary_key: ["company_id", "id"], name: "vehicle_changes_run_tenant"
  add_foreign_key "delivery_run_vehicle_changes", "users"
  add_foreign_key "delivery_run_vehicle_changes", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "vehicle_changes_user_tenant"
  add_foreign_key "delivery_run_vehicle_changes", "vehicles", column: ["company_id", "from_vehicle_id"], primary_key: ["company_id", "id"], name: "vehicle_changes_from_tenant"
  add_foreign_key "delivery_run_vehicle_changes", "vehicles", column: ["company_id", "to_vehicle_id"], primary_key: ["company_id", "id"], name: "vehicle_changes_to_tenant"
  add_foreign_key "delivery_runs", "companies"
  add_foreign_key "delivery_runs", "users", column: "driver_id"
  add_foreign_key "delivery_runs", "users", column: ["company_id", "driver_id"], primary_key: ["company_id", "id"], name: "fk_delivery_runs_driver_id_tenant"
  add_foreign_key "delivery_runs", "vehicles"
  add_foreign_key "delivery_runs", "vehicles", column: ["company_id", "vehicle_id"], primary_key: ["company_id", "id"], name: "runs_vehicle_tenant"
  add_foreign_key "delivery_runs", "weekly_route_templates", column: ["company_id", "weekly_route_template_id"], primary_key: ["company_id", "id"]
  add_foreign_key "delivery_schedule_exceptions", "companies"
  add_foreign_key "delivery_schedule_exceptions", "delivery_schedules"
  add_foreign_key "delivery_schedule_exceptions", "delivery_schedules", column: ["company_id", "delivery_schedule_id"], primary_key: ["company_id", "id"], name: "schedule_exceptions_tenant_schedule"
  add_foreign_key "delivery_schedule_items", "companies"
  add_foreign_key "delivery_schedule_items", "delivery_schedules"
  add_foreign_key "delivery_schedule_items", "delivery_schedules", column: ["company_id", "delivery_schedule_id"], primary_key: ["company_id", "id"], name: "fk_delivery_schedule_items_delivery_schedule_id_tenant"
  add_foreign_key "delivery_schedule_items", "products"
  add_foreign_key "delivery_schedule_items", "products", column: ["company_id", "product_id"], primary_key: ["company_id", "id"], name: "fk_delivery_schedule_items_product_id_tenant"
  add_foreign_key "delivery_schedules", "companies"
  add_foreign_key "delivery_schedules", "customers"
  add_foreign_key "delivery_schedules", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "fk_delivery_schedules_customer_id_tenant"
  add_foreign_key "delivery_schedules", "driver_profiles"
  add_foreign_key "delivery_schedules", "driver_profiles", column: ["company_id", "driver_profile_id"], primary_key: ["company_id", "id"], name: "schedules_driver_profile_tenant"
  add_foreign_key "delivery_status_events", "companies"
  add_foreign_key "delivery_status_events", "delivery_orders", column: ["company_id", "delivery_order_id"], primary_key: ["company_id", "id"], name: "status_events_delivery_order_tenant"
  add_foreign_key "delivery_status_events", "delivery_runs", column: ["company_id", "delivery_run_id"], primary_key: ["company_id", "id"], name: "status_events_delivery_run_tenant"
  add_foreign_key "delivery_status_events", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "status_events_user_tenant"
  add_foreign_key "driver_locations", "companies"
  add_foreign_key "driver_locations", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"]
  add_foreign_key "driver_profile_link_events", "companies"
  add_foreign_key "driver_profile_link_events", "driver_profiles"
  add_foreign_key "driver_profile_link_events", "driver_profiles", column: ["company_id", "driver_profile_id"], primary_key: ["company_id", "id"], name: "driver_profile_link_events_profile_tenant"
  add_foreign_key "driver_profile_link_events", "users"
  add_foreign_key "driver_profile_link_events", "users", column: "actor_id"
  add_foreign_key "driver_profile_link_events", "users", column: ["company_id", "actor_id"], primary_key: ["company_id", "id"], name: "driver_profile_link_events_actor_tenant"
  add_foreign_key "driver_profile_link_events", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "driver_profile_link_events_user_tenant"
  add_foreign_key "driver_profiles", "companies"
  add_foreign_key "driver_profiles", "users"
  add_foreign_key "driver_profiles", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "driver_profiles_user_tenant"
  add_foreign_key "driver_sync_operations", "companies"
  add_foreign_key "driver_sync_operations", "delivery_runs"
  add_foreign_key "driver_sync_operations", "delivery_runs", column: ["company_id", "delivery_run_id"], primary_key: ["company_id", "id"], name: "driver_sync_run_tenant"
  add_foreign_key "driver_sync_operations", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "driver_sync_user_tenant"
  add_foreign_key "driver_work_periods", "companies"
  add_foreign_key "driver_work_periods", "users", column: ["company_id", "driver_id"], primary_key: ["company_id", "id"], name: "driver_work_period_tenant_driver"
  add_foreign_key "geocoding_cache_entries", "companies"
  add_foreign_key "incident_causes", "companies"
  add_foreign_key "incident_photos", "companies"
  add_foreign_key "incident_photos", "incidents", column: ["company_id", "incident_id"], primary_key: ["company_id", "id"], name: "incident_photos_incident_tenant"
  add_foreign_key "incident_photos", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "incident_photos_user_tenant"
  add_foreign_key "incidents", "companies"
  add_foreign_key "incidents", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "incidents_customer_tenant"
  add_foreign_key "incidents", "delivery_runs", column: ["company_id", "delivery_run_id"], primary_key: ["company_id", "id"], name: "incidents_delivery_run_tenant"
  add_foreign_key "incidents", "delivery_runs", column: ["company_id", "retry_delivery_run_id"], primary_key: ["company_id", "id"], name: "incidents_tenant_retry_run"
  add_foreign_key "incidents", "incident_causes", column: ["company_id", "incident_cause_id"], primary_key: ["company_id", "id"], name: "incidents_tenant_cause"
  add_foreign_key "incidents", "incidents", column: ["company_id", "parent_incident_id"], primary_key: ["company_id", "id"], name: "incidents_tenant_parent"
  add_foreign_key "incidents", "users", column: ["company_id", "assigned_to_id"], primary_key: ["company_id", "id"], name: "incidents_assigned_to_tenant"
  add_foreign_key "incidents", "users", column: ["company_id", "driver_id"], primary_key: ["company_id", "id"], name: "incidents_driver_tenant"
  add_foreign_key "incidents", "users", column: ["company_id", "reporter_id"], primary_key: ["company_id", "id"], name: "incidents_reporter_tenant"
  add_foreign_key "internal_notices", "companies"
  add_foreign_key "internal_notices", "incidents", column: ["company_id", "incident_id"], primary_key: ["company_id", "id"], name: "internal_notices_incident_tenant"
  add_foreign_key "internal_notices", "users", column: ["company_id", "sender_id"], primary_key: ["company_id", "id"], name: "internal_notices_sender_tenant"
  add_foreign_key "internal_notices", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "internal_notices_user_tenant"
  add_foreign_key "internal_notices", "workflow_tasks", column: ["company_id", "workflow_task_id"], primary_key: ["company_id", "id"], name: "internal_notices_workflow_task_tenant"
  add_foreign_key "manual_route_calculations", "companies"
  add_foreign_key "manual_route_calculations", "delivery_runs"
  add_foreign_key "manual_route_calculations", "delivery_runs", column: ["company_id", "delivery_run_id"], primary_key: ["company_id", "id"], name: "manual_calculation_run_tenant"
  add_foreign_key "operation_import_groups", "companies"
  add_foreign_key "operation_import_groups", "customers"
  add_foreign_key "operation_import_groups", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "operation_groups_customer_tenant"
  add_foreign_key "operation_import_groups", "driver_profiles"
  add_foreign_key "operation_import_groups", "driver_profiles", column: ["company_id", "driver_profile_id"], primary_key: ["company_id", "id"], name: "operation_groups_driver_tenant"
  add_foreign_key "operation_import_groups", "operation_imports"
  add_foreign_key "operation_import_groups", "operation_imports", column: ["company_id", "operation_import_id"], primary_key: ["company_id", "id"], name: "operation_groups_import_tenant"
  add_foreign_key "operation_import_rows", "companies"
  add_foreign_key "operation_import_rows", "operation_import_groups"
  add_foreign_key "operation_import_rows", "operation_import_groups", column: ["company_id", "operation_import_group_id"], primary_key: ["company_id", "id"], name: "operation_rows_group_tenant"
  add_foreign_key "operation_import_rows", "operation_imports"
  add_foreign_key "operation_import_rows", "operation_imports", column: ["company_id", "operation_import_id"], primary_key: ["company_id", "id"], name: "operation_rows_import_tenant"
  add_foreign_key "operation_imports", "companies"
  add_foreign_key "operation_imports", "users", column: "initiated_by_id"
  add_foreign_key "operation_imports", "users", column: ["company_id", "initiated_by_id"], primary_key: ["company_id", "id"], name: "operation_import_user_tenant"
  add_foreign_key "platform_prospect_activities", "platform_admins"
  add_foreign_key "platform_prospect_activities", "platform_prospects"
  add_foreign_key "platform_prospect_import_rows", "platform_prospect_imports"
  add_foreign_key "platform_prospect_import_rows", "platform_prospects"
  add_foreign_key "platform_prospect_imports", "platform_admins"
  add_foreign_key "platform_prospects", "companies"
  add_foreign_key "platform_sessions", "platform_admins"
  add_foreign_key "product_imports", "companies"
  add_foreign_key "products", "companies"
  add_foreign_key "recurring_preparation_requests", "companies"
  add_foreign_key "route_optimization_proposals", "companies"
  add_foreign_key "route_optimization_proposals", "delivery_runs"
  add_foreign_key "route_optimization_proposals", "delivery_runs", column: ["delivery_run_id", "company_id"], primary_key: ["id", "company_id"]
  add_foreign_key "route_optimization_proposals", "users", column: "applied_by_id"
  add_foreign_key "route_optimization_proposals", "users", column: "requested_by_id"
  add_foreign_key "route_optimization_proposals", "users", column: ["applied_by_id", "company_id"], primary_key: ["id", "company_id"]
  add_foreign_key "route_optimization_proposals", "users", column: ["requested_by_id", "company_id"], primary_key: ["id", "company_id"]
  add_foreign_key "route_publications", "companies"
  add_foreign_key "route_publications", "delivery_runs"
  add_foreign_key "route_publications", "delivery_runs", column: ["delivery_run_id", "company_id"], primary_key: ["id", "company_id"]
  add_foreign_key "route_publications", "route_optimization_proposals", column: "proposal_id"
  add_foreign_key "route_publications", "route_optimization_proposals", column: ["proposal_id", "company_id"], primary_key: ["id", "company_id"]
  add_foreign_key "route_publications", "users", column: "requested_by_id"
  add_foreign_key "route_publications", "users", column: ["requested_by_id", "company_id"], primary_key: ["id", "company_id"]
  add_foreign_key "routing_cache_entries", "companies"
  add_foreign_key "sessions", "users"
  add_foreign_key "solid_queue_batch_executions", "solid_queue_batches", column: "batch_id", on_delete: :cascade
  add_foreign_key "solid_queue_batch_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "users", "companies"
  add_foreign_key "users", "vehicles", column: ["company_id", "usual_vehicle_id"], primary_key: ["company_id", "id"], name: "users_tenant_usual_vehicle"
  add_foreign_key "vehicle_unavailabilities", "companies"
  add_foreign_key "vehicle_unavailabilities", "vehicles", column: ["company_id", "vehicle_id"], primary_key: ["company_id", "id"], name: "vehicle_unavailability_tenant_vehicle"
  add_foreign_key "vehicles", "companies"
  add_foreign_key "visits", "companies"
  add_foreign_key "visits", "customers"
  add_foreign_key "visits", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "fk_visits_customer_id_tenant"
  add_foreign_key "visits", "delivery_runs"
  add_foreign_key "visits", "delivery_runs", column: ["company_id", "delivery_run_id"], primary_key: ["company_id", "id"], name: "fk_visits_delivery_run_id_tenant"
  add_foreign_key "visits", "delivery_schedules"
  add_foreign_key "visits", "delivery_schedules", column: ["company_id", "customer_id", "delivery_schedule_id"], primary_key: ["company_id", "customer_id", "id"], name: "fk_visits_schedule_customer_tenant"
  add_foreign_key "visits", "users", column: ["company_id", "confirmed_by_id"], primary_key: ["company_id", "id"], name: "visits_confirmer_tenant"
  add_foreign_key "weekly_route_exceptions", "companies"
  add_foreign_key "weekly_route_members", "delivery_schedules", column: ["company_id", "delivery_schedule_id"], primary_key: ["company_id", "id"]
  add_foreign_key "weekly_route_members", "weekly_route_templates", column: ["company_id", "weekly_route_template_id"], primary_key: ["company_id", "id"]
  add_foreign_key "weekly_route_templates", "companies"
  add_foreign_key "weekly_route_templates", "users", column: ["company_id", "driver_id"], primary_key: ["company_id", "id"]
  add_foreign_key "weekly_route_templates", "vehicles", column: ["company_id", "vehicle_id"], primary_key: ["company_id", "id"]
  add_foreign_key "workflow_commands", "companies"
  add_foreign_key "workflow_commands", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "workflow_commands_user_tenant"
  add_foreign_key "workflow_events", "companies"
  add_foreign_key "workflow_events", "incidents", column: ["company_id", "incident_id"], primary_key: ["company_id", "id"], name: "workflow_events_incident_tenant"
  add_foreign_key "workflow_events", "users", column: ["company_id", "user_id"], primary_key: ["company_id", "id"], name: "workflow_events_user_tenant"
  add_foreign_key "workflow_events", "workflow_tasks", column: ["company_id", "workflow_task_id"], primary_key: ["company_id", "id"], name: "workflow_events_workflow_task_tenant"
  add_foreign_key "workflow_tasks", "companies"
  add_foreign_key "workflow_tasks", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "workflow_tasks_customer_tenant"
  add_foreign_key "workflow_tasks", "delivery_orders", column: ["company_id", "customer_id", "delivery_order_id"], primary_key: ["company_id", "customer_id", "id"], name: "task_order_customer_tenant"
  add_foreign_key "workflow_tasks", "delivery_orders", column: ["company_id", "delivery_order_id"], primary_key: ["company_id", "id"], name: "workflow_tasks_delivery_order_tenant"
  add_foreign_key "workflow_tasks", "delivery_runs", column: ["company_id", "delivery_run_id"], primary_key: ["company_id", "id"], name: "workflow_tasks_delivery_run_tenant"
  add_foreign_key "workflow_tasks", "incidents", column: ["company_id", "incident_id"], primary_key: ["company_id", "id"], name: "workflow_tasks_incident_tenant"
  add_foreign_key "workflow_tasks", "users", column: ["company_id", "assignee_id"], primary_key: ["company_id", "id"], name: "workflow_tasks_assignee_tenant"
  add_foreign_key "workflow_tasks", "users", column: ["company_id", "creator_id"], primary_key: ["company_id", "id"], name: "workflow_tasks_creator_tenant"
end
