# Ejecutar con rails runner sólo dentro de la base aislada de ensayo.
require "json"
require "digest"
require "set"
expected = ENV.fetch("RUTAHOY_TEST_DATABASE")
connection = ActiveRecord::Base.connection
abort "Base de ensayo inválida" unless Rails.env.test? && expected.match?(/\Arutahoy_test_[a-z0-9_]+\z/) && connection.select_value("SELECT current_database()") == expected

tables = connection.tables.sort - %w[ar_internal_metadata schema_migrations]
catalog_refresh_ids = if ENV["CATALOG_TIMESTAMP_REFRESH"] == "1" && connection.data_source_exists?("customer_products") &&
    connection.column_exists?(:products, :historical_key) && connection.column_exists?(:customers, :water_usual_20l)
  connection.select_values(<<~SQL).map(&:to_i).to_set
    SELECT cp.id FROM customer_products cp
    JOIN customers c ON c.id = cp.customer_id
    JOIN products p ON p.id = cp.product_id
    JOIN companies co ON co.id = c.company_id
    WHERE co.business_type = 'water_delivery' AND
      ((p.historical_key = 'water_20l' AND c.water_usual_20l > 0) OR
       (p.historical_key = 'water_12l' AND c.water_usual_12l > 0))
  SQL
else
  Set.new
end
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
    row.delete("updated_at") if table == "customer_products" && catalog_refresh_ids.include?(row.fetch("id").to_i)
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
