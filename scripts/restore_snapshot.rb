# Ejecutar con rails runner sólo dentro de la base aislada de ensayo.
require "json"
require "digest"
expected = ENV.fetch("RUTAHOY_TEST_DATABASE")
connection = ActiveRecord::Base.connection
abort "Base de ensayo inválida" unless Rails.env.test? && expected.match?(/\Arutahoy_test_[a-z0-9_]+\z/) && connection.select_value("SELECT current_database()") == expected

tables = %w[companies users customers stops customer_schedules customer_products products
  delivery_routes sync_operations water_account_entries water_payments water_closure_corrections
  water_container_movements customer_container_balances returnable_container_types route_reconciliations
  route_load_movements deliveries delivery_attempts stop_product_lines stop_evidences sync_operation_evidences
  active_storage_blobs active_storage_attachments]
previous = ARGV.first ? JSON.parse(File.read(ARGV.first)) : nil
abort "Tablas perdidas en la actualización" if previous && (previous.keys - connection.tables).any?
snapshot = tables.filter_map do |table|
  next unless connection.data_source_exists?(table)
  columns = previous ? previous.dig(table, "columns") : connection.columns(table).map(&:name)
  if table == "customer_container_balances" && ENV["CONTAINER_REVIEW_BACKFILL"] == "1"
    columns -= %w[opening_known needs_review historical_unverified updated_at]
  end
  next unless columns
  missing = columns - connection.columns(table).map(&:name)
  abort "Columnas perdidas en #{table}: #{missing.join(', ')}" if missing.any?
  digest = Digest::SHA256.new
  totals = Hash.new { |hash, key| hash[key] = BigDecimal("0") }
  count = 0
  connection.select_all("SELECT #{columns.map { |column| connection.quote_column_name(column) }.join(', ')} FROM #{connection.quote_table_name(table)} ORDER BY id").each do |row|
    # PostgreSQL serializa time como HH:MM:SS; el contrato de repasos conserva HH:MM.
    row["postponement_time"] = row["postponement_time"].to_s[0, 5] if row["postponement_time"].present?
    row.each do |key, value|
      if key.match?(/amount|price|balance|quantity|cash|collected|sale_difference|water_(delivered|returned|planned|pending)/) && value.to_s.match?(/\A-?\d+(\.\d+)?\z/)
        totals[key] += BigDecimal(value.to_s)
      end
    end
    digest.update(JSON.generate(row.sort.to_h))
    digest.update("\n")
    count += 1
  end
  [ table, { columns: columns, count: count, totals: totals.sort.to_h.transform_values { |number| number.to_s("F") }, fingerprint: digest.hexdigest } ]
end.to_h
puts JSON.pretty_generate(snapshot)
