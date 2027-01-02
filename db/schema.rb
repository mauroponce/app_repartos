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

ActiveRecord::Schema[8.1].define(version: 2027_01_02_000000) do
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

  create_table "commercial_opportunities", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "product_id"
    t.bigint "source_stop_id"
    t.bigint "result_stop_id"
    t.bigint "handled_by_id"
    t.string "key", null: false
    t.string "kind", null: false
    t.string "status", default: "pending", null: false
    t.string "source_signature", null: false
    t.text "explanation", null: false
    t.text "suggested_action", null: false
    t.jsonb "details", default: {}, null: false
    t.datetime "handled_at"
    t.datetime "generated_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "result_action"
    t.index ["company_id", "customer_id", "status"], name: "idx_on_company_id_customer_id_status_c09a1a9505"
    t.index ["company_id", "key"], name: "index_commercial_opportunities_on_company_id_and_key", unique: true
    t.index ["company_id", "status", "kind"], name: "idx_on_company_id_status_kind_1b100e6b3b"
    t.index ["company_id"], name: "index_commercial_opportunities_on_company_id"
    t.index ["customer_id"], name: "index_commercial_opportunities_on_customer_id"
    t.index ["handled_by_id"], name: "index_commercial_opportunities_on_handled_by_id"
    t.index ["product_id"], name: "index_commercial_opportunities_on_product_id"
    t.index ["result_stop_id"], name: "index_commercial_opportunities_on_result_stop_id"
    t.index ["source_stop_id"], name: "index_commercial_opportunities_on_source_stop_id"
    t.check_constraint "result_action IS NULL OR (result_action::text = ANY (ARRAY['create_order'::character varying, 'create_sale'::character varying, 'close_stop'::character varying]::text[]))", name: "commercial_opportunities_valid_result_action"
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
    t.boolean "demo", default: false, null: false
    t.boolean "water_enabled", default: false, null: false
    t.decimal "water_price_20l", precision: 12, scale: 2
    t.decimal "water_price_12l", precision: 12, scale: 2
    t.string "business_type", default: "general_delivery", null: false
    t.boolean "water_20l_enabled", default: true, null: false
    t.boolean "water_12l_enabled", default: true, null: false
    t.boolean "dynamic_delivery_enabled", default: false, null: false
    t.boolean "driver_orders_enabled", default: false, null: false
    t.boolean "driver_spontaneous_sales_enabled", default: false, null: false
    t.boolean "driver_independent_collections_enabled", default: false, null: false
    t.boolean "driver_customer_creation_enabled", default: false, null: false
    t.boolean "driver_customer_recurrence_enabled", default: false, null: false
    t.string "load_control_mode", default: "off", null: false
    t.boolean "commercial_suggestions_enabled", default: false, null: false
    t.integer "commercial_min_purchases", default: 4, null: false
    t.decimal "commercial_delay_multiplier", precision: 2, scale: 1, default: "1.5", null: false
    t.boolean "report_email_enabled", default: false, null: false
    t.string "report_email_frequency", default: "daily", null: false
    t.integer "report_email_hour", default: 19, null: false
    t.jsonb "report_email_days", default: [1, 2, 3, 4, 5, 6, 7], null: false
    t.jsonb "report_email_recipients", default: [], null: false
    t.boolean "water_catalog_only", default: false, null: false
    t.text "support_summary"
    t.boolean "driver_visit_only", default: false, null: false
    t.string "driver_operation_mode", default: "operation", null: false
    t.string "driver_app_short_name"
    t.boolean "depot_location_manually_confirmed", default: false, null: false
    t.index ["demo"], name: "index_companies_on_single_demo", unique: true, where: "(demo = true)"
    t.index ["depot_locality_id"], name: "index_companies_on_depot_locality_id"
    t.check_constraint "NOT commercial_suggestions_enabled OR business_type::text = 'water_delivery'::text", name: "companies_commercial_suggestions_water_only"
    t.check_constraint "NOT depot_location_manually_confirmed OR depot_location_confirmed AND depot_latitude IS NOT NULL AND depot_longitude IS NOT NULL", name: "companies_manual_depot_location_integrity"
    t.check_constraint "NOT dynamic_delivery_enabled OR business_type::text = 'water_delivery'::text", name: "companies_dynamic_delivery_water_only"
    t.check_constraint "business_type::text = ANY (ARRAY['general_delivery'::character varying, 'water_delivery'::character varying]::text[])", name: "companies_valid_business_type"
    t.check_constraint "commercial_delay_multiplier >= 1.3 AND commercial_delay_multiplier <= 2.5", name: "companies_commercial_delay_multiplier_valid"
    t.check_constraint "commercial_min_purchases >= 4 AND commercial_min_purchases <= 8", name: "companies_commercial_min_purchases_valid"
    t.check_constraint "default_departure_time::text ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'::text AND default_service_minutes >= 0 AND default_service_minutes <= 240", name: "companies_valid_routing_defaults"
    t.check_constraint "depot_latitude IS NULL AND depot_longitude IS NULL OR depot_latitude IS NOT NULL AND depot_longitude IS NOT NULL AND depot_latitude >= '-90'::integer::numeric AND depot_latitude <= 90::numeric AND depot_longitude >= '-180'::integer::numeric AND depot_longitude <= 180::numeric", name: "companies_valid_depot_coordinates"
    t.check_constraint "driver_operation_mode::text = ANY (ARRAY['sale_only'::character varying, 'operation'::character varying]::text[])", name: "companies_driver_operation_mode_valid"
    t.check_constraint "load_control_mode::text = ANY (ARRAY['off'::character varying, 'informative'::character varying, 'strict'::character varying]::text[])", name: "companies_valid_load_control_mode"
    t.check_constraint "report_email_frequency::text = ANY (ARRAY['daily'::character varying, 'weekly'::character varying]::text[])", name: "companies_report_frequency_valid"
    t.check_constraint "report_email_hour >= 0 AND report_email_hour <= 23", name: "companies_report_hour_valid"
    t.check_constraint "water_price_20l >= 0::numeric AND water_price_12l >= 0::numeric AND (business_type::text = 'water_delivery'::text AND water_enabled AND (water_catalog_only AND dynamic_delivery_enabled OR NOT water_catalog_only AND (water_20l_enabled OR water_12l_enabled) AND (NOT water_20l_enabled OR water_price_20l IS NOT NULL) AND (NOT water_12l_enabled OR water_price_12l IS NOT NULL)) OR business_type::text = 'general_delivery'::text AND NOT water_catalog_only AND (NOT water_enabled OR water_price_20l IS NOT NULL AND water_price_12l IS NOT NULL))", name: "companies_valid_water_prices"
  end

  create_table "company_contacts", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id"
    t.string "name", null: false
    t.string "role"
    t.string "phone"
    t.string "normalized_phone"
    t.string "email"
    t.boolean "primary", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "user_id"], name: "index_company_contacts_on_company_id_and_user_id", unique: true, where: "(user_id IS NOT NULL)"
    t.index ["company_id"], name: "index_company_contacts_on_company_id"
    t.index ["email"], name: "index_company_contacts_on_email"
    t.index ["normalized_phone"], name: "index_company_contacts_on_normalized_phone"
    t.index ["user_id"], name: "index_company_contacts_on_user_id"
  end

  create_table "customer_container_balances", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "returnable_container_type_id", null: false
    t.integer "quantity", default: 0, null: false
    t.boolean "opening_known", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "needs_review", default: false, null: false
    t.bigint "last_physical_count_movement_id"
    t.boolean "historical_unverified", default: false, null: false
    t.index ["company_id", "customer_id", "returnable_container_type_id"], name: "index_customer_container_balances_unique", unique: true
    t.index ["company_id", "needs_review"], name: "index_container_balances_review"
    t.index ["company_id", "returnable_container_type_id"], name: "index_customer_container_balances_type"
    t.index ["company_id"], name: "index_customer_container_balances_on_company_id"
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
    t.string "normalized_external_code"
    t.integer "water_initial_20l"
    t.integer "water_initial_12l"
    t.integer "water_usual_20l"
    t.integer "water_usual_12l"
    t.decimal "water_opening_debt", precision: 12, scale: 2
    t.decimal "water_opening_credit", precision: 12, scale: 2
    t.index ["company_id"], name: "index_customer_import_rows_on_company_id"
    t.index ["customer_id"], name: "index_customer_import_rows_on_customer_id"
    t.index ["customer_import_id", "location_status"], name: "idx_on_customer_import_id_location_status_4d34d97a85"
    t.index ["customer_import_id", "row_number"], name: "idx_on_customer_import_id_row_number_e6ae5208fb", unique: true
    t.index ["customer_import_id"], name: "index_customer_import_rows_on_customer_import_id"
    t.index ["locality_id"], name: "index_customer_import_rows_on_locality_id"
    t.check_constraint "(water_opening_debt IS NULL OR water_opening_debt >= 0::numeric) AND (water_opening_credit IS NULL OR water_opening_credit >= 0::numeric) AND (COALESCE(water_opening_debt, 0::numeric) = 0::numeric OR COALESCE(water_opening_credit, 0::numeric) = 0::numeric)", name: "customer_import_rows_valid_water_opening"
    t.check_constraint "(water_usual_20l IS NULL OR water_usual_20l >= 0) AND (water_usual_12l IS NULL OR water_usual_12l >= 0)", name: "customer_import_rows_valid_water_usual"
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

  create_table "customer_products", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "product_id", null: false
    t.integer "usual_quantity"
    t.decimal "special_price", precision: 12, scale: 2
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "customer_id", "product_id"], name: "index_customer_products_unique", unique: true
    t.index ["company_id", "product_id"], name: "index_customer_products_on_company_id_and_product_id"
    t.index ["company_id"], name: "index_customer_products_on_company_id"
    t.check_constraint "special_price IS NULL OR special_price >= 0::numeric", name: "customer_products_nonnegative_price"
    t.check_constraint "usual_quantity IS NOT NULL OR special_price IS NOT NULL", name: "customer_products_not_empty"
    t.check_constraint "usual_quantity IS NULL OR usual_quantity >= 0", name: "customer_products_nonnegative_quantity"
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
    t.bigint "usual_driver_id"
    t.integer "usual_order"
    t.index ["company_id", "active", "weekday"], name: "index_customer_schedules_on_company_id_and_active_and_weekday"
    t.index ["company_id"], name: "index_customer_schedules_on_company_id"
    t.index ["customer_id", "weekday"], name: "index_customer_schedules_on_customer_id_and_weekday"
    t.index ["customer_id"], name: "index_customer_schedules_on_customer_id"
    t.index ["usual_driver_id"], name: "index_customer_schedules_on_usual_driver_id"
    t.check_constraint "time_window_mode IS NULL OR (time_window_mode::text = ANY (ARRAY['any'::character varying::text, 'morning'::character varying::text, 'afternoon'::character varying::text, 'preferred'::character varying::text, 'window'::character varying::text]))", name: "customer_schedules_valid_time_mode"
    t.check_constraint "usual_order IS NULL OR usual_order > 0", name: "customer_schedules_usual_order_positive"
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
    t.string "external_code"
    t.integer "water_usual_20l", default: 0, null: false
    t.integer "water_balance_20l", default: 0, null: false
    t.integer "water_usual_12l", default: 0, null: false
    t.integer "water_balance_12l", default: 0, null: false
    t.boolean "water_account_opening_known", default: false, null: false
    t.boolean "water_balance_20l_known", default: true, null: false
    t.boolean "water_balance_12l_known", default: true, null: false
    t.bigint "created_by_id"
    t.text "container_note"
    t.string "location_precision"
    t.index ["company_id", "active", "name"], name: "index_customers_on_company_id_and_active_and_name"
    t.index ["company_id", "external_code"], name: "index_customers_on_company_and_external_code", unique: true, where: "(external_code IS NOT NULL)"
    t.index ["company_id", "id"], name: "index_customers_on_company_id_and_id", unique: true
    t.index ["company_id", "location_status"], name: "index_customers_on_company_id_and_location_status"
    t.index ["company_id", "usual_driver_id"], name: "index_customers_on_company_id_and_usual_driver_id"
    t.index ["company_id"], name: "index_customers_on_company_id"
    t.index ["created_by_id"], name: "index_customers_on_created_by_id"
    t.index ["locality_id"], name: "index_customers_on_locality_id"
    t.index ["usual_driver_id"], name: "index_customers_on_usual_driver_id"
    t.check_constraint "NOT location_manually_confirmed OR location_status::text = 'confirmed'::text AND latitude IS NOT NULL AND longitude IS NOT NULL", name: "customers_manual_confirmation_integrity"
    t.check_constraint "latitude IS NULL AND longitude IS NULL OR latitude IS NOT NULL AND longitude IS NOT NULL AND latitude >= '-90'::integer::numeric AND latitude <= 90::numeric AND longitude >= '-180'::integer::numeric AND longitude <= 180::numeric", name: "customers_valid_coordinates"
    t.check_constraint "location_status::text = ANY (ARRAY['confirmed'::character varying::text, 'needs_review'::character varying::text, 'unlocated'::character varying::text])", name: "customers_valid_location_status"
    t.check_constraint "time_window_mode::text = ANY (ARRAY['any'::character varying::text, 'morning'::character varying::text, 'afternoon'::character varying::text, 'preferred'::character varying::text, 'window'::character varying::text])", name: "customers_valid_time_window_mode"
    t.check_constraint "water_usual_20l >= 0 AND water_usual_12l >= 0 AND water_balance_20l >= 0 AND water_balance_12l >= 0", name: "customers_valid_water_quantities"
    t.check_constraint "window_start IS NULL AND window_end IS NULL OR window_start IS NOT NULL AND window_end IS NOT NULL AND window_end > window_start", name: "customers_valid_time_window_range"
  end

  create_table "deliveries", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "stop_id", null: false
    t.string "external_code"
    t.string "remito_number"
    t.date "scheduled_date", null: false
    t.integer "packages_count", default: 0, null: false
    t.decimal "weight_kg", precision: 10, scale: 2
    t.decimal "amount_to_collect", precision: 12, scale: 2
    t.text "notes"
    t.string "window_start"
    t.string "window_end"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "customer_id", "scheduled_date", "remito_number"], name: "index_deliveries_on_customer_date_remito", unique: true, where: "(remito_number IS NOT NULL)"
    t.index ["company_id", "external_code"], name: "index_deliveries_on_company_and_external_code", unique: true, where: "(external_code IS NOT NULL)"
    t.index ["company_id", "scheduled_date"], name: "index_deliveries_on_company_id_and_scheduled_date"
    t.index ["company_id"], name: "index_deliveries_on_company_id"
    t.index ["customer_id"], name: "index_deliveries_on_customer_id"
    t.index ["stop_id"], name: "index_deliveries_on_stop_id"
    t.check_constraint "external_code IS NOT NULL OR remito_number IS NOT NULL", name: "deliveries_require_identity"
    t.check_constraint "packages_count >= 0", name: "deliveries_nonnegative_packages"
  end

  create_table "delivery_attempts", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_id", null: false
    t.bigint "stop_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "stop_id"], name: "index_delivery_attempts_on_company_id_and_stop_id"
    t.index ["company_id"], name: "index_delivery_attempts_on_company_id"
    t.index ["delivery_id", "stop_id"], name: "index_delivery_attempts_on_delivery_id_and_stop_id", unique: true
    t.index ["delivery_id"], name: "index_delivery_attempts_on_delivery_id"
    t.index ["stop_id"], name: "index_delivery_attempts_on_stop_id"
  end

  create_table "delivery_import_rows", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_import_id", null: false
    t.bigint "customer_id"
    t.bigint "delivery_id"
    t.integer "row_number", null: false
    t.jsonb "data", default: {}, null: false
    t.string "status", default: "review", null: false
    t.text "message"
    t.boolean "excluded", default: false, null: false
    t.boolean "update_existing", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "status"], name: "index_delivery_import_rows_on_company_id_and_status"
    t.index ["company_id"], name: "index_delivery_import_rows_on_company_id"
    t.index ["customer_id"], name: "index_delivery_import_rows_on_customer_id"
    t.index ["delivery_id"], name: "index_delivery_import_rows_on_delivery_id"
    t.index ["delivery_import_id", "row_number"], name: "idx_on_delivery_import_id_row_number_96af78e69b", unique: true
    t.index ["delivery_import_id"], name: "index_delivery_import_rows_on_delivery_import_id"
  end

  create_table "delivery_imports", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "uploaded_by_id", null: false
    t.string "filename", null: false
    t.string "status", default: "review", null: false
    t.integer "total_rows", default: 0, null: false
    t.integer "created_count", default: 0, null: false
    t.integer "updated_count", default: 0, null: false
    t.integer "duplicate_count", default: 0, null: false
    t.jsonb "ignored_headers", default: [], null: false
    t.datetime "committed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_delivery_imports_on_company_id"
    t.index ["uploaded_by_id"], name: "index_delivery_imports_on_uploaded_by_id"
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
    t.check_constraint "kind::text = ANY (ARRAY['created'::character varying, 'published'::character varying, 'driver_changed'::character varying, 'vehicle_changed'::character varying, 'started'::character varying, 'incident_reported'::character varying, 'completed'::character varying, 'stop_corrected'::character varying]::text[])", name: "delivery_route_events_valid_kind"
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

  create_table "intelligent_reports", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "period_kind", null: false
    t.date "period_start", null: false
    t.date "period_end", null: false
    t.jsonb "snapshot", default: {}, null: false
    t.datetime "generated_at"
    t.datetime "send_attempted_at"
    t.datetime "sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "period_kind", "period_start"], name: "index_intelligent_reports_unique_period", unique: true
    t.index ["company_id"], name: "index_intelligent_reports_on_company_id"
    t.check_constraint "period_kind::text = ANY (ARRAY['daily'::character varying, 'weekly'::character varying, 'monthly'::character varying]::text[])", name: "intelligent_reports_valid_kind"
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

  create_table "login_throttles", force: :cascade do |t|
    t.string "key_digest", null: false
    t.integer "failed_count", default: 0, null: false
    t.datetime "blocked_until"
    t.datetime "last_attempt_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key_digest"], name: "index_login_throttles_on_key_digest", unique: true
  end

  create_table "products", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "returnable_container_type_id"
    t.string "name", null: false
    t.decimal "price", precision: 12, scale: 2
    t.string "sale_unit", default: "unit", null: false
    t.integer "position", default: 0, null: false
    t.string "historical_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "external_code"
    t.datetime "deleted_at"
    t.index ["company_id", "deleted_at"], name: "index_products_on_company_id_and_deleted_at"
    t.index ["company_id", "external_code"], name: "index_products_on_company_and_external_code", unique: true, where: "(external_code IS NOT NULL)"
    t.index ["company_id", "historical_key"], name: "index_products_on_company_id_and_historical_key", unique: true
    t.index ["company_id", "id"], name: "index_products_on_company_id_and_id", unique: true
    t.index ["company_id", "position"], name: "index_products_on_company_id_and_position"
    t.index ["company_id", "returnable_container_type_id"], name: "index_products_on_company_and_container_type"
    t.index ["company_id"], name: "index_products_on_company_id"
    t.check_constraint "\"position\" >= 0", name: "products_nonnegative_position"
    t.check_constraint "historical_key IS NULL OR (historical_key::text = ANY (ARRAY['water_20l'::character varying, 'water_12l'::character varying]::text[]))", name: "products_valid_historical_key"
    t.check_constraint "length(TRIM(BOTH FROM name)) > 0", name: "products_name_present"
    t.check_constraint "price IS NULL OR price >= 0::numeric", name: "products_nonnegative_price"
    t.check_constraint "sale_unit::text = ANY (ARRAY['unit'::character varying, 'pack'::character varying, 'crate'::character varying]::text[])", name: "products_valid_sale_unit"
  end

  create_table "returnable_container_types", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.string "name", null: false
    t.string "historical_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "external_code"
    t.index "company_id, lower(regexp_replace(btrim((name)::text), '[[:space:]]+'::text, ' '::text, 'g'::text))", name: "index_container_types_normalized_name", unique: true
    t.index ["company_id", "external_code"], name: "index_container_types_on_company_and_external_code", unique: true, where: "(external_code IS NOT NULL)"
    t.index ["company_id", "historical_key"], name: "idx_on_company_id_historical_key_eabab5e565", unique: true
    t.index ["company_id", "id"], name: "index_returnable_container_types_on_company_id_and_id", unique: true
    t.index ["company_id"], name: "index_returnable_container_types_on_company_id"
    t.check_constraint "historical_key IS NULL OR (historical_key::text = ANY (ARRAY['water_20l'::character varying, 'water_12l'::character varying]::text[]))", name: "container_types_valid_historical_key"
    t.check_constraint "length(TRIM(BOTH FROM name)) > 0", name: "container_types_name_present"
  end

  create_table "route_load_movements", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_route_id", null: false
    t.bigint "actor_id", null: false
    t.bigint "product_id"
    t.bigint "returnable_container_type_id"
    t.bigint "sync_operation_id"
    t.string "kind", null: false
    t.integer "quantity", null: false
    t.string "origin", null: false
    t.text "reason"
    t.datetime "occurred_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_route_load_movements_on_actor_id"
    t.index ["company_id"], name: "index_route_load_movements_on_company_id"
    t.index ["delivery_route_id"], name: "index_route_load_movements_on_delivery_route_id"
    t.index ["product_id"], name: "index_route_load_movements_on_product_id"
    t.index ["returnable_container_type_id"], name: "index_route_load_movements_on_returnable_container_type_id"
    t.index ["sync_operation_id", "kind", "product_id"], name: "index_route_load_product_sync", unique: true, where: "((sync_operation_id IS NOT NULL) AND (product_id IS NOT NULL))"
    t.index ["sync_operation_id", "kind", "returnable_container_type_id"], name: "index_route_load_container_sync", unique: true, where: "((sync_operation_id IS NOT NULL) AND (returnable_container_type_id IS NOT NULL))"
    t.index ["sync_operation_id"], name: "index_route_load_movements_on_sync_operation_id"
    t.check_constraint "(product_id IS NULL) <> (returnable_container_type_id IS NULL)", name: "route_load_movements_one_item"
    t.check_constraint "kind::text = ANY (ARRAY['initial'::character varying, 'replenishment'::character varying, 'customer_return'::character varying, 'return_to_depot'::character varying, 'loss'::character varying, 'breakage'::character varying, 'container_load'::character varying, 'container_return'::character varying, 'adjustment_in'::character varying, 'adjustment_out'::character varying]::text[])", name: "route_load_movements_valid_kind"
    t.check_constraint "quantity > 0", name: "route_load_movements_positive_quantity"
  end

  create_table "route_reconciliations", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "delivery_route_id", null: false
    t.bigint "confirmed_by_id", null: false
    t.decimal "expected_cash", precision: 12, scale: 2, null: false
    t.decimal "counted_cash", precision: 12, scale: 2, null: false
    t.decimal "difference", precision: 12, scale: 2, null: false
    t.decimal "collected_total", precision: 12, scale: 2, null: false
    t.text "reason"
    t.datetime "confirmed_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.jsonb "collections_snapshot", default: {}, null: false
    t.jsonb "load_snapshot", default: {}, null: false
    t.index ["company_id"], name: "index_route_reconciliations_on_company_id"
    t.index ["confirmed_by_id"], name: "index_route_reconciliations_on_confirmed_by_id"
    t.index ["delivery_route_id"], name: "index_route_reconciliations_on_delivery_route_id", unique: true
  end

  create_table "sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "solid_cable_messages", force: :cascade do |t|
    t.binary "channel", null: false
    t.binary "payload", null: false
    t.datetime "created_at", null: false
    t.bigint "channel_hash", null: false
    t.index ["channel_hash"], name: "index_solid_cable_messages_on_channel_hash"
    t.index ["created_at"], name: "index_solid_cable_messages_on_created_at"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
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

  create_table "stop_product_lines", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "stop_id", null: false
    t.bigint "product_id", null: false
    t.string "product_name", null: false
    t.string "sale_unit", null: false
    t.integer "planned_quantity", default: 0, null: false
    t.integer "delivered_quantity", default: 0, null: false
    t.integer "pending_quantity", default: 0, null: false
    t.decimal "unit_price", precision: 12, scale: 2
    t.boolean "operational", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "returnable_container_type_id"
    t.integer "containers_per_unit"
    t.boolean "container_snapshot_known", default: false, null: false
    t.boolean "requested", default: false, null: false
    t.index ["company_id", "product_id"], name: "index_stop_product_lines_on_company_id_and_product_id"
    t.index ["company_id", "stop_id", "product_id"], name: "index_stop_product_lines_unique", unique: true
    t.index ["company_id"], name: "index_stop_product_lines_on_company_id"
    t.check_constraint "NOT container_snapshot_known OR returnable_container_type_id IS NULL AND containers_per_unit IS NULL OR returnable_container_type_id IS NOT NULL AND containers_per_unit IS NOT NULL AND containers_per_unit > 0", name: "stop_lines_valid_container_snapshot"
    t.check_constraint "length(TRIM(BOTH FROM product_name)) > 0", name: "stop_product_lines_name_present"
    t.check_constraint "operational OR delivered_quantity = 0 AND pending_quantity = 0", name: "stop_product_lines_prepared_not_delivered"
    t.check_constraint "planned_quantity >= 0 AND delivered_quantity >= 0 AND pending_quantity >= 0", name: "stop_product_lines_nonnegative_quantities"
    t.check_constraint "sale_unit::text = ANY (ARRAY['unit'::character varying, 'pack'::character varying, 'crate'::character varying]::text[])", name: "stop_product_lines_valid_unit"
    t.check_constraint "unit_price IS NULL OR unit_price >= 0::numeric", name: "stop_product_lines_nonnegative_price"
  end

  create_table "stop_resolutions", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "original_stop_id", null: false
    t.bigint "target_stop_id"
    t.bigint "resolved_by_id", null: false
    t.string "kind", null: false
    t.text "reason"
    t.datetime "resolved_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_stop_resolutions_on_company_id"
    t.index ["original_stop_id"], name: "index_stop_resolutions_on_original_stop_id", unique: true
    t.index ["resolved_by_id"], name: "index_stop_resolutions_on_resolved_by_id"
    t.index ["target_stop_id"], name: "index_stop_resolutions_on_target_stop_id"
    t.check_constraint "kind::text = 'rescheduled'::text AND target_stop_id IS NOT NULL OR kind::text = 'skipped'::text AND target_stop_id IS NULL", name: "stop_resolutions_valid_kind_target"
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
    t.string "collection_exception_reason"
    t.integer "water_planned_20l", default: 0, null: false
    t.integer "water_delivered_20l", default: 0, null: false
    t.integer "water_returned_20l", default: 0, null: false
    t.decimal "water_unit_price_20l", precision: 12, scale: 2
    t.integer "water_planned_12l", default: 0, null: false
    t.integer "water_delivered_12l", default: 0, null: false
    t.integer "water_returned_12l", default: 0, null: false
    t.decimal "water_unit_price_12l", precision: 12, scale: 2
    t.boolean "water_demand_confirmed", default: false, null: false
    t.integer "water_pending_20l_count", default: 0, null: false
    t.integer "water_pending_12l_count", default: 0, null: false
    t.string "water_plan_source", default: "manual", null: false
    t.boolean "dynamic_delivery_required", default: false, null: false
    t.bigint "water_usual_driver_id"
    t.integer "water_usual_order"
    t.boolean "water_schedule_snapshot", default: false, null: false
    t.datetime "postponed_at"
    t.text "postponement_reason"
    t.integer "postponement_count", default: 0, null: false
    t.string "postponement_time"
    t.boolean "catalog_only", default: false, null: false
    t.boolean "assignment_locked", default: false, null: false
    t.boolean "time_window_locked", default: false, null: false
    t.uuid "creation_key"
    t.string "address_snapshot"
    t.decimal "latitude_snapshot", precision: 10, scale: 7
    t.decimal "longitude_snapshot", precision: 10, scale: 7
    t.string "location_status_snapshot"
    t.string "location_precision_snapshot"
    t.string "province_snapshot"
    t.string "address_details_snapshot"
    t.index ["closed_by_id"], name: "index_stops_on_closed_by_id"
    t.index ["company_id", "creation_key"], name: "index_stops_on_company_id_and_creation_key", unique: true, where: "(creation_key IS NOT NULL)"
    t.index ["company_id", "id"], name: "index_stops_on_company_id_and_id", unique: true
    t.index ["company_id", "scheduled_date", "customer_schedule_id"], name: "index_stops_unique_daily_schedule", unique: true, where: "(customer_schedule_id IS NOT NULL)"
    t.index ["company_id", "scheduled_date", "delivery_route_id"], name: "idx_on_company_id_scheduled_date_delivery_route_id_31b4899cef"
    t.index ["company_id"], name: "index_stops_on_company_id"
    t.index ["customer_id"], name: "index_stops_on_customer_id"
    t.index ["customer_schedule_id"], name: "index_stops_on_customer_schedule_id"
    t.index ["delivery_route_id", "position"], name: "index_stops_on_delivery_route_id_and_position"
    t.index ["delivery_route_id"], name: "index_stops_on_delivery_route_id"
    t.index ["water_usual_driver_id"], name: "index_stops_on_water_usual_driver_id"
    t.check_constraint "NOT catalog_only OR dynamic_delivery_required", name: "stops_catalog_only_dynamic"
    t.check_constraint "\"position\" >= 0", name: "stops_nonnegative_position"
    t.check_constraint "failure_reason IS NULL OR (failure_reason::text = ANY (ARRAY['absent'::character varying::text, 'closed'::character varying::text, 'rejected'::character varying::text, 'address_not_found'::character varying::text, 'other'::character varying::text]))", name: "stops_valid_failure_reason"
    t.check_constraint "payment_method IS NULL OR (payment_method::text = ANY (ARRAY['cash'::character varying::text, 'transfer'::character varying::text, 'check'::character varying::text, 'other'::character varying::text]))", name: "stops_valid_payment_method"
    t.check_constraint "postponement_count >= 0", name: "stops_nonnegative_postponement_count"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'visited'::character varying, 'delivered'::character varying, 'no_purchase'::character varying, 'partially_delivered'::character varying, 'not_delivered'::character varying, 'rescheduled'::character varying, 'skipped'::character varying]::text[])", name: "stops_valid_status"
    t.check_constraint "time_window_mode::text = ANY (ARRAY['any'::character varying::text, 'morning'::character varying::text, 'afternoon'::character varying::text, 'preferred'::character varying::text, 'window'::character varying::text])", name: "stops_valid_time_window_mode"
    t.check_constraint "water_plan_source::text = ANY (ARRAY['manual'::character varying, 'automatic'::character varying]::text[])", name: "stops_valid_water_plan_source"
    t.check_constraint "water_planned_20l >= 0 AND water_planned_12l >= 0 AND water_delivered_20l >= 0 AND water_delivered_12l >= 0 AND water_returned_20l >= 0 AND water_returned_12l >= 0 AND water_pending_20l_count >= 0 AND water_pending_12l_count >= 0 AND (water_unit_price_20l IS NULL OR water_unit_price_20l >= 0::numeric) AND (water_unit_price_12l IS NULL OR water_unit_price_12l >= 0::numeric)", name: "stops_valid_water_quantities"
    t.check_constraint "water_usual_order IS NULL OR water_usual_order > 0", name: "stops_water_usual_order_positive"
  end

  create_table "support_accesses", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "super_admin_id", null: false
    t.bigint "represented_user_id", null: false
    t.string "reason", null: false
    t.datetime "started_at", null: false
    t.datetime "ended_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_support_accesses_on_company_id"
    t.index ["represented_user_id"], name: "index_support_accesses_on_represented_user_id"
    t.index ["super_admin_id"], name: "index_support_accesses_on_super_admin_id"
  end

  create_table "support_actions", force: :cascade do |t|
    t.bigint "support_access_id", null: false
    t.string "http_method", null: false
    t.string "path", null: false
    t.string "controller_action", null: false
    t.jsonb "record_ids", default: {}, null: false
    t.integer "response_status", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["support_access_id"], name: "index_support_actions_on_support_access_id"
  end

  create_table "support_audit_entries", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "user_id"
    t.string "actor", null: false
    t.string "action", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.jsonb "changeset", default: {}, null: false
    t.datetime "created_at", null: false
    t.index ["company_id", "created_at"], name: "index_support_audit_entries_on_company_id_and_created_at"
    t.index ["company_id"], name: "index_support_audit_entries_on_company_id"
    t.index ["user_id"], name: "index_support_audit_entries_on_user_id"
  end

  create_table "support_case_events", force: :cascade do |t|
    t.bigint "support_case_id", null: false
    t.bigint "company_id", null: false
    t.datetime "occurred_at", null: false
    t.string "kind", null: false
    t.string "actor", null: false
    t.bigint "user_id"
    t.text "content", null: false
    t.jsonb "metadata", default: {}, null: false
    t.string "reference"
    t.string "operation_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "occurred_at"], name: "index_support_case_events_on_company_id_and_occurred_at"
    t.index ["company_id"], name: "index_support_case_events_on_company_id"
    t.index ["support_case_id", "operation_id"], name: "index_support_case_events_on_support_case_id_and_operation_id", unique: true, where: "(operation_id IS NOT NULL)"
    t.index ["support_case_id"], name: "index_support_case_events_on_support_case_id"
    t.index ["user_id"], name: "index_support_case_events_on_user_id"
  end

  create_table "support_cases", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "company_contact_id"
    t.bigint "related_case_id"
    t.string "title", null: false
    t.text "description"
    t.string "kind", default: "incident", null: false
    t.string "origin", default: "internal", null: false
    t.string "priority", default: "normal", null: false
    t.string "status", default: "pending", null: false
    t.string "scope", default: "company", null: false
    t.string "product_area"
    t.string "request_key"
    t.datetime "opened_at", null: false
    t.datetime "last_activity_at", null: false
    t.datetime "resolved_at"
    t.bigint "assignee_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["assignee_id"], name: "index_support_cases_on_assignee_id"
    t.index ["company_contact_id"], name: "index_support_cases_on_company_contact_id"
    t.index ["company_id", "request_key"], name: "index_support_cases_on_company_id_and_request_key", unique: true, where: "(request_key IS NOT NULL)"
    t.index ["company_id", "status", "last_activity_at"], name: "idx_on_company_id_status_last_activity_at_ac8cbf0c66"
    t.index ["company_id"], name: "index_support_cases_on_company_id"
    t.index ["related_case_id"], name: "index_support_cases_on_related_case_id"
  end

  create_table "sync_operation_evidences", force: :cascade do |t|
    t.bigint "sync_operation_id", null: false
    t.bigint "company_id", null: false
    t.uuid "evidence_uuid", null: false
    t.string "kind", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "resolved_payment_id"
    t.bigint "resolved_by_id"
    t.datetime "resolved_at"
    t.text "resolution_reason"
    t.index ["company_id", "evidence_uuid"], name: "index_sync_operation_evidences_on_company_id_and_evidence_uuid", unique: true
    t.index ["company_id"], name: "index_sync_operation_evidences_on_company_id"
    t.index ["resolved_by_id"], name: "index_sync_operation_evidences_on_resolved_by_id"
    t.index ["resolved_payment_id"], name: "index_sync_operation_evidences_on_resolved_payment_id"
    t.index ["sync_operation_id"], name: "index_sync_operation_evidences_on_sync_operation_id"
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
    t.bigint "resolved_by_id"
    t.bigint "confirmed_operation_id"
    t.datetime "resolved_at"
    t.text "resolution_reason"
    t.string "resolution_decision"
    t.datetime "customer_version_from"
    t.datetime "customer_version_to"
    t.bigint "customer_id"
    t.jsonb "load_warnings", default: [], null: false
    t.index ["company_id", "operation_id"], name: "index_sync_operations_on_company_id_and_operation_id", unique: true
    t.index ["company_id", "user_id", "customer_version_from", "customer_version_to"], name: "index_sync_operations_customer_version_chain"
    t.index ["company_id"], name: "index_sync_operations_on_company_id"
    t.index ["confirmed_operation_id"], name: "index_sync_operations_on_confirmed_operation_id"
    t.index ["customer_id"], name: "index_sync_operations_on_customer_id"
    t.index ["delivery_route_id"], name: "index_sync_operations_on_delivery_route_id"
    t.index ["resolved_by_id"], name: "index_sync_operations_on_resolved_by_id"
    t.index ["stop_id"], name: "index_sync_operations_on_stop_id"
    t.index ["user_id"], name: "index_sync_operations_on_user_id"
    t.check_constraint "action::text = ANY (ARRAY['close_stop'::character varying, 'confirm_visit'::character varying, 'reopen_visit'::character varying, 'postpone_stop'::character varying, 'cancel_postponement'::character varying, 'start_route'::character varying, 'finish_route'::character varying, 'create_order'::character varying, 'create_sale'::character varying, 'collect_payment'::character varying, 'create_customer'::character varying, 'create_schedule'::character varying, 'create_visit'::character varying, 'replenish_load'::character varying, 'mark_commercial_opportunity'::character varying]::text[])", name: "sync_operations_valid_action"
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

  create_table "water_account_entries", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "stop_id"
    t.bigint "payment_id"
    t.bigint "actor_id"
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.string "kind", null: false
    t.text "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "office_request_id"
    t.bigint "water_closure_correction_id"
    t.index ["actor_id"], name: "index_water_account_entries_on_actor_id"
    t.index ["company_id", "customer_id", "id"], name: "index_water_account_entries_on_customer_order"
    t.index ["company_id"], name: "index_water_account_entries_on_company_id"
    t.index ["customer_id"], name: "index_water_account_entries_on_customer_id"
    t.index ["customer_id"], name: "index_water_account_entries_on_opening_customer", unique: true, where: "((kind)::text = 'opening'::text)"
    t.index ["office_request_id"], name: "index_water_account_entries_on_office_request_id", unique: true, where: "(office_request_id IS NOT NULL)"
    t.index ["payment_id"], name: "index_water_account_entries_on_payment", unique: true, where: "(payment_id IS NOT NULL)"
    t.index ["payment_id"], name: "index_water_account_entries_on_payment_id"
    t.index ["stop_id"], name: "index_water_account_entries_on_sale_stop", unique: true, where: "((kind)::text = 'sale'::text)"
    t.index ["stop_id"], name: "index_water_account_entries_on_stop_id"
    t.index ["water_closure_correction_id"], name: "index_water_entries_on_closure_correction"
    t.index ["water_closure_correction_id"], name: "index_water_entries_unique_closure_correction", unique: true, where: "(water_closure_correction_id IS NOT NULL)"
    t.check_constraint "amount <> 0::numeric", name: "water_account_entries_nonzero_amount"
    t.check_constraint "kind::text = ANY (ARRAY['opening'::character varying, 'sale'::character varying, 'payment'::character varying, 'adjustment'::character varying, 'reversal'::character varying]::text[])", name: "water_account_entries_valid_kind"
  end

  create_table "water_closure_corrections", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "stop_id", null: false
    t.bigint "actor_id", null: false
    t.bigint "sync_operation_id", null: false
    t.uuid "correction_id", null: false
    t.text "reason", null: false
    t.jsonb "request_data", null: false
    t.jsonb "before_state", null: false
    t.jsonb "after_state", null: false
    t.decimal "sale_difference", precision: 14, scale: 2, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_water_closure_corrections_on_actor_id"
    t.index ["company_id", "correction_id"], name: "idx_on_company_id_correction_id_bcf5ca0265", unique: true
    t.index ["company_id"], name: "index_water_closure_corrections_on_company_id"
    t.index ["stop_id"], name: "index_water_closure_corrections_on_stop_id"
    t.index ["sync_operation_id"], name: "index_water_closure_corrections_on_sync_operation_id"
  end

  create_table "water_container_movements", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "stop_id"
    t.bigint "sync_operation_id"
    t.bigint "actor_id"
    t.integer "size_liters"
    t.string "kind", null: false
    t.integer "delta", null: false
    t.integer "balance_before", null: false
    t.integer "balance_after", null: false
    t.text "reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "returnable_container_type_id"
    t.bigint "water_closure_correction_id"
    t.bigint "physical_count_reference_id"
    t.boolean "applied_to_balance", default: true, null: false
    t.index ["actor_id"], name: "index_water_container_movements_on_actor_id"
    t.index ["company_id", "applied_to_balance"], name: "index_water_movements_reconciliation"
    t.index ["company_id", "customer_id", "returnable_container_type_id", "id"], name: "index_water_movements_customer_type"
    t.index ["company_id", "customer_id", "size_liters", "id"], name: "index_water_movements_on_customer_size"
    t.index ["company_id"], name: "index_water_container_movements_on_company_id"
    t.index ["customer_id"], name: "index_water_container_movements_on_customer_id"
    t.index ["stop_id"], name: "index_water_container_movements_on_stop_id"
    t.index ["sync_operation_id", "returnable_container_type_id"], name: "index_water_movements_operation_type", unique: true, where: "((sync_operation_id IS NOT NULL) AND (returnable_container_type_id IS NOT NULL))"
    t.index ["sync_operation_id", "size_liters"], name: "index_water_movements_on_operation_size", unique: true, where: "(sync_operation_id IS NOT NULL)"
    t.index ["sync_operation_id"], name: "index_water_container_movements_on_sync_operation_id"
    t.index ["water_closure_correction_id", "returnable_container_type_id"], name: "index_water_movements_unique_correction_type", unique: true, where: "(water_closure_correction_id IS NOT NULL)"
    t.index ["water_closure_correction_id"], name: "index_water_movements_on_closure_correction"
    t.check_constraint "((size_liters = ANY (ARRAY[12, 20])) OR size_liters IS NULL AND returnable_container_type_id IS NOT NULL) AND balance_after = (balance_before + delta)", name: "water_movements_valid_balance"
  end

  create_table "water_import_locations", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "water_workbook_v2_import_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "confirmed_by_id"
    t.jsonb "address_snapshot", default: {}, null: false
    t.string "status", default: "pending", null: false
    t.string "found_address"
    t.decimal "latitude", precision: 10, scale: 7
    t.decimal "longitude", precision: 10, scale: 7
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_water_import_locations_on_company_id"
    t.index ["confirmed_by_id"], name: "index_water_import_locations_on_confirmed_by_id"
    t.index ["customer_id"], name: "index_water_import_locations_on_customer_id"
    t.index ["water_workbook_v2_import_id", "customer_id"], name: "idx_water_import_locations_unique", unique: true
    t.index ["water_workbook_v2_import_id"], name: "idx_water_import_locations_import"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'exact'::character varying, 'review'::character varying, 'not_found'::character varying, 'error'::character varying, 'stale'::character varying, 'confirmed'::character varying, 'protected'::character varying]::text[])", name: "water_import_locations_valid_status"
  end

  create_table "water_payments", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "stop_id"
    t.bigint "sync_operation_id"
    t.bigint "actor_id"
    t.bigint "reviewed_by_id"
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.string "method", null: false
    t.string "status", null: false
    t.string "source", null: false
    t.string "reference"
    t.text "review_reason"
    t.datetime "received_at", null: false
    t.datetime "reviewed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "office_request_id"
    t.bigint "delivery_route_id"
    t.index ["actor_id"], name: "index_water_payments_on_actor_id"
    t.index ["company_id"], name: "index_water_payments_on_company_id"
    t.index ["customer_id"], name: "index_water_payments_on_customer_id"
    t.index ["delivery_route_id"], name: "index_water_payments_on_delivery_route_id"
    t.index ["office_request_id"], name: "index_water_payments_on_office_request_id", unique: true, where: "(office_request_id IS NOT NULL)"
    t.index ["reviewed_by_id"], name: "index_water_payments_on_reviewed_by_id"
    t.index ["stop_id"], name: "index_water_payments_on_stop_id"
    t.index ["sync_operation_id", "method"], name: "index_water_payments_on_operation_method", unique: true, where: "(sync_operation_id IS NOT NULL)"
    t.index ["sync_operation_id"], name: "index_water_payments_on_sync_operation_id"
    t.check_constraint "amount > 0::numeric", name: "water_payments_positive_amount"
    t.check_constraint "method::text = ANY (ARRAY['cash'::character varying, 'transfer'::character varying]::text[])", name: "water_payments_valid_method"
    t.check_constraint "source::text = ANY (ARRAY['driver'::character varying, 'office'::character varying]::text[])", name: "water_payments_valid_source"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'confirmed'::character varying, 'rejected'::character varying]::text[])", name: "water_payments_valid_status"
  end

  create_table "water_workbook_v2_drafts", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "actor_id", null: false
    t.bigint "water_workbook_v2_import_id"
    t.uuid "import_key", null: false
    t.string "file_digest", null: false
    t.integer "contract_version", default: 2, null: false
    t.string "status", default: "review", null: false
    t.date "reference_date", null: false
    t.text "approval_reference"
    t.string "review_digest"
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_water_workbook_v2_drafts_on_actor_id"
    t.index ["company_id", "import_key"], name: "index_water_workbook_v2_drafts_on_company_id_and_import_key", unique: true
    t.index ["company_id"], name: "index_water_workbook_v2_drafts_on_company_id"
    t.index ["expires_at"], name: "index_water_workbook_v2_drafts_on_expires_at"
    t.index ["water_workbook_v2_import_id"], name: "index_water_v2_drafts_on_import"
    t.check_constraint "contract_version = 2", name: "water_v2_drafts_valid_version"
    t.check_constraint "status::text = ANY (ARRAY['review'::character varying, 'completed'::character varying]::text[])", name: "water_v2_drafts_valid_status"
  end

  create_table "water_workbook_v2_imports", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "actor_id", null: false
    t.string "import_key", null: false
    t.string "content_digest", null: false
    t.string "review_digest", null: false
    t.date "reference_date", null: false
    t.integer "contract_version", default: 2, null: false
    t.jsonb "summary", default: {}, null: false
    t.datetime "confirmed_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_water_workbook_v2_imports_on_actor_id"
    t.index ["company_id", "id"], name: "index_water_workbook_v2_imports_on_company_id_and_id", unique: true
    t.index ["company_id", "import_key"], name: "index_water_workbook_v2_imports_on_company_id_and_import_key", unique: true
    t.index ["company_id"], name: "index_water_workbook_v2_imports_on_company_id"
  end

  create_table "water_workbook_v2_openings", force: :cascade do |t|
    t.bigint "company_id", null: false
    t.bigint "customer_id", null: false
    t.bigint "water_workbook_v2_import_id", null: false
    t.bigint "returnable_container_type_id"
    t.string "kind", null: false
    t.decimal "amount", precision: 12, scale: 2
    t.integer "quantity"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id", "customer_id", "returnable_container_type_id"], name: "index_water_v2_openings_container_unique", unique: true, where: "((kind)::text = 'container'::text)"
    t.index ["company_id", "customer_id"], name: "index_water_v2_openings_account_unique", unique: true, where: "((kind)::text = 'account'::text)"
    t.index ["company_id"], name: "index_water_workbook_v2_openings_on_company_id"
    t.index ["customer_id"], name: "index_water_workbook_v2_openings_on_customer_id"
    t.index ["returnable_container_type_id"], name: "index_water_v2_openings_on_type"
    t.index ["water_workbook_v2_import_id"], name: "index_water_v2_openings_on_import"
    t.check_constraint "kind::text = 'account'::text AND amount IS NOT NULL AND quantity IS NULL AND returnable_container_type_id IS NULL OR kind::text = 'container'::text AND amount IS NULL AND quantity IS NOT NULL AND quantity >= 0 AND returnable_container_type_id IS NOT NULL", name: "water_v2_openings_valid_values"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "commercial_opportunities", "companies"
  add_foreign_key "commercial_opportunities", "customers"
  add_foreign_key "commercial_opportunities", "products"
  add_foreign_key "commercial_opportunities", "stops", column: "result_stop_id"
  add_foreign_key "commercial_opportunities", "stops", column: "source_stop_id"
  add_foreign_key "commercial_opportunities", "users", column: "handled_by_id"
  add_foreign_key "companies", "localities", column: "depot_locality_id"
  add_foreign_key "company_contacts", "companies"
  add_foreign_key "company_contacts", "users"
  add_foreign_key "customer_container_balances", "companies"
  add_foreign_key "customer_container_balances", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "fk_container_balances_customer_company"
  add_foreign_key "customer_container_balances", "returnable_container_types", column: ["company_id", "returnable_container_type_id"], primary_key: ["company_id", "id"], name: "fk_container_balances_type_company"
  add_foreign_key "customer_import_rows", "companies"
  add_foreign_key "customer_import_rows", "customer_imports"
  add_foreign_key "customer_import_rows", "customers"
  add_foreign_key "customer_import_rows", "localities"
  add_foreign_key "customer_imports", "companies"
  add_foreign_key "customer_imports", "users", column: "uploaded_by_id"
  add_foreign_key "customer_products", "companies"
  add_foreign_key "customer_products", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "fk_customer_products_customer_company"
  add_foreign_key "customer_products", "products", column: ["company_id", "product_id"], primary_key: ["company_id", "id"], name: "fk_customer_products_product_company"
  add_foreign_key "customer_schedules", "companies"
  add_foreign_key "customer_schedules", "customers"
  add_foreign_key "customer_schedules", "users", column: "usual_driver_id"
  add_foreign_key "customers", "companies"
  add_foreign_key "customers", "localities"
  add_foreign_key "customers", "users", column: "created_by_id"
  add_foreign_key "customers", "users", column: "usual_driver_id"
  add_foreign_key "deliveries", "companies"
  add_foreign_key "deliveries", "customers"
  add_foreign_key "deliveries", "stops"
  add_foreign_key "delivery_attempts", "companies"
  add_foreign_key "delivery_attempts", "deliveries"
  add_foreign_key "delivery_attempts", "stops"
  add_foreign_key "delivery_import_rows", "companies"
  add_foreign_key "delivery_import_rows", "customers"
  add_foreign_key "delivery_import_rows", "deliveries"
  add_foreign_key "delivery_import_rows", "delivery_imports"
  add_foreign_key "delivery_imports", "companies"
  add_foreign_key "delivery_imports", "users", column: "uploaded_by_id"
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
  add_foreign_key "intelligent_reports", "companies"
  add_foreign_key "products", "companies"
  add_foreign_key "products", "returnable_container_types", column: ["company_id", "returnable_container_type_id"], primary_key: ["company_id", "id"], name: "fk_products_container_type_company"
  add_foreign_key "returnable_container_types", "companies"
  add_foreign_key "route_load_movements", "companies"
  add_foreign_key "route_load_movements", "delivery_routes"
  add_foreign_key "route_load_movements", "products"
  add_foreign_key "route_load_movements", "returnable_container_types"
  add_foreign_key "route_load_movements", "sync_operations"
  add_foreign_key "route_load_movements", "users", column: "actor_id"
  add_foreign_key "route_reconciliations", "companies"
  add_foreign_key "route_reconciliations", "delivery_routes"
  add_foreign_key "route_reconciliations", "users", column: "confirmed_by_id"
  add_foreign_key "sessions", "users"
  add_foreign_key "solid_queue_batch_executions", "solid_queue_batches", column: "batch_id", on_delete: :cascade
  add_foreign_key "solid_queue_batch_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "stop_evidences", "companies"
  add_foreign_key "stop_evidences", "stops"
  add_foreign_key "stop_evidences", "users", column: "uploaded_by_id"
  add_foreign_key "stop_product_lines", "companies"
  add_foreign_key "stop_product_lines", "products", column: ["company_id", "product_id"], primary_key: ["company_id", "id"], name: "fk_stop_product_lines_product_company"
  add_foreign_key "stop_product_lines", "returnable_container_types", column: ["company_id", "returnable_container_type_id"], primary_key: ["company_id", "id"], name: "fk_stop_lines_container_type_company"
  add_foreign_key "stop_product_lines", "stops", column: ["company_id", "stop_id"], primary_key: ["company_id", "id"], name: "fk_stop_product_lines_stop_company"
  add_foreign_key "stop_resolutions", "companies"
  add_foreign_key "stop_resolutions", "stops", column: "original_stop_id"
  add_foreign_key "stop_resolutions", "stops", column: "target_stop_id"
  add_foreign_key "stop_resolutions", "users", column: "resolved_by_id"
  add_foreign_key "stops", "companies"
  add_foreign_key "stops", "customer_schedules"
  add_foreign_key "stops", "customers"
  add_foreign_key "stops", "delivery_routes"
  add_foreign_key "stops", "users", column: "closed_by_id"
  add_foreign_key "stops", "users", column: "water_usual_driver_id", on_delete: :nullify
  add_foreign_key "support_accesses", "companies"
  add_foreign_key "support_accesses", "users", column: "represented_user_id"
  add_foreign_key "support_accesses", "users", column: "super_admin_id"
  add_foreign_key "support_actions", "support_accesses"
  add_foreign_key "support_audit_entries", "companies"
  add_foreign_key "support_audit_entries", "users"
  add_foreign_key "support_case_events", "companies"
  add_foreign_key "support_case_events", "support_cases"
  add_foreign_key "support_case_events", "users"
  add_foreign_key "support_cases", "companies"
  add_foreign_key "support_cases", "company_contacts"
  add_foreign_key "support_cases", "support_cases", column: "related_case_id"
  add_foreign_key "support_cases", "users", column: "assignee_id"
  add_foreign_key "sync_operation_evidences", "companies"
  add_foreign_key "sync_operation_evidences", "sync_operations"
  add_foreign_key "sync_operation_evidences", "users", column: "resolved_by_id"
  add_foreign_key "sync_operation_evidences", "water_payments", column: "resolved_payment_id"
  add_foreign_key "sync_operations", "companies"
  add_foreign_key "sync_operations", "customers"
  add_foreign_key "sync_operations", "delivery_routes"
  add_foreign_key "sync_operations", "stops"
  add_foreign_key "sync_operations", "sync_operations", column: "confirmed_operation_id"
  add_foreign_key "sync_operations", "users"
  add_foreign_key "sync_operations", "users", column: "resolved_by_id"
  add_foreign_key "users", "companies"
  add_foreign_key "users", "vehicles", column: "usual_vehicle_id"
  add_foreign_key "vehicles", "companies"
  add_foreign_key "water_account_entries", "companies"
  add_foreign_key "water_account_entries", "customers"
  add_foreign_key "water_account_entries", "stops"
  add_foreign_key "water_account_entries", "users", column: "actor_id"
  add_foreign_key "water_account_entries", "water_closure_corrections"
  add_foreign_key "water_account_entries", "water_payments", column: "payment_id"
  add_foreign_key "water_closure_corrections", "companies"
  add_foreign_key "water_closure_corrections", "stops"
  add_foreign_key "water_closure_corrections", "sync_operations"
  add_foreign_key "water_closure_corrections", "users", column: "actor_id"
  add_foreign_key "water_container_movements", "companies"
  add_foreign_key "water_container_movements", "customers"
  add_foreign_key "water_container_movements", "returnable_container_types", column: ["company_id", "returnable_container_type_id"], primary_key: ["company_id", "id"], name: "fk_water_movements_type_company"
  add_foreign_key "water_container_movements", "stops"
  add_foreign_key "water_container_movements", "sync_operations"
  add_foreign_key "water_container_movements", "users", column: "actor_id"
  add_foreign_key "water_container_movements", "water_closure_corrections"
  add_foreign_key "water_import_locations", "companies"
  add_foreign_key "water_import_locations", "customers"
  add_foreign_key "water_import_locations", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "fk_water_import_locations_customer_company"
  add_foreign_key "water_import_locations", "users", column: "confirmed_by_id"
  add_foreign_key "water_import_locations", "water_workbook_v2_imports"
  add_foreign_key "water_import_locations", "water_workbook_v2_imports", column: ["company_id", "water_workbook_v2_import_id"], primary_key: ["company_id", "id"], name: "fk_water_import_locations_import_company"
  add_foreign_key "water_payments", "companies"
  add_foreign_key "water_payments", "customers"
  add_foreign_key "water_payments", "delivery_routes"
  add_foreign_key "water_payments", "stops"
  add_foreign_key "water_payments", "sync_operations"
  add_foreign_key "water_payments", "users", column: "actor_id"
  add_foreign_key "water_payments", "users", column: "reviewed_by_id"
  add_foreign_key "water_workbook_v2_drafts", "companies"
  add_foreign_key "water_workbook_v2_drafts", "users", column: "actor_id"
  add_foreign_key "water_workbook_v2_drafts", "water_workbook_v2_imports"
  add_foreign_key "water_workbook_v2_imports", "companies"
  add_foreign_key "water_workbook_v2_imports", "users", column: "actor_id"
  add_foreign_key "water_workbook_v2_openings", "companies"
  add_foreign_key "water_workbook_v2_openings", "customers"
  add_foreign_key "water_workbook_v2_openings", "customers", column: ["company_id", "customer_id"], primary_key: ["company_id", "id"], name: "fk_water_v2_openings_customer_company"
  add_foreign_key "water_workbook_v2_openings", "returnable_container_types"
  add_foreign_key "water_workbook_v2_openings", "returnable_container_types", column: ["company_id", "returnable_container_type_id"], primary_key: ["company_id", "id"], name: "fk_water_v2_openings_type_company"
  add_foreign_key "water_workbook_v2_openings", "water_workbook_v2_imports"
  add_foreign_key "water_workbook_v2_openings", "water_workbook_v2_imports", column: ["company_id", "water_workbook_v2_import_id"], primary_key: ["company_id", "id"], name: "fk_water_v2_openings_import_company"
end
