# Ejecutar sólo en una base aislada de ensayo, antes y después de la migración.
require "json"
expected = ENV.fetch("RUTAHOY_TEST_DATABASE")
connection = ActiveRecord::Base.connection
abort "Base de ensayo inválida" unless Rails.env.test? && expected.match?(/\Arutahoy_test_[a-z0-9_]+\z/) &&
  connection.select_value("SELECT current_database()") == expected

review = connection.column_exists?(:customer_container_balances, :needs_review) ? "balance.needs_review" : "FALSE"
historical = connection.column_exists?(:customer_container_balances, :historical_unverified) ? "balance.historical_unverified" : "FALSE"
rows = connection.select_all(<<~SQL).to_a
  SELECT balance.id, balance.quantity, balance.opening_known, #{review} AS needs_review,
    #{historical} AS historical_unverified, balance.updated_at,
    NOT EXISTS (SELECT 1 FROM water_container_movements movement
      WHERE movement.company_id = balance.company_id AND movement.customer_id = balance.customer_id
        AND movement.returnable_container_type_id = balance.returnable_container_type_id
        AND movement.kind IN ('initial', 'balance_correction')) AS unbacked
  FROM customer_container_balances balance ORDER BY balance.id
SQL
current = JSON.parse(JSON.generate(rows)).index_by { |row| row.fetch("id").to_s }
if ARGV.first
  previous = JSON.parse(File.read(ARGV.first))
  abort "Cambió la lista de cantidades" unless previous.keys == current.keys
  flagged = 0
  previous.each do |id, before|
    after = current.fetch(id)
    should_flag = before.fetch("opening_known") && before.fetch("unbacked")
    expected_flags = should_flag ? [ false, true, true ] : before.values_at("opening_known", "needs_review", "historical_unverified")
    abort "Apertura histórica alterada fuera de lo previsto: #{id}" unless after.fetch("quantity") == before.fetch("quantity") &&
      after.values_at("opening_known", "needs_review", "historical_unverified") == expected_flags &&
      (should_flag || after.fetch("updated_at") == before.fetch("updated_at"))
    flagged += 1 if should_flag
  end
  puts "#{flagged} aperturas señaladas; las demás marcas permanecen intactas"
else
  puts JSON.generate(current)
end
