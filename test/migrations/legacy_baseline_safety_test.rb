require "test_helper"
require Rails.root.join("db/migrate/20261214000000_create_rutahoy_baseline")

class LegacyBaselineSafetyTest < ActiveSupport::TestCase
  test "the baseline preserves a populated legacy database and rejects incomplete history" do
    connection = ApplicationRecord.connection

    connection.transaction(requires_new: true) do
      connection.execute("DELETE FROM schema_migrations WHERE version = '20261214080000'")
      assert_raises(ActiveRecord::IrreversibleMigration) { CreateRutahoyBaseline.new.up }

      connection.execute("INSERT INTO schema_migrations (version) VALUES ('20261214080000')")
      company_id = connection.select_value(<<~SQL)
        INSERT INTO companies (name, created_at, updated_at)
        VALUES ('Baseline safety fixture', now(), now())
        RETURNING id
      SQL
      CreateRutahoyBaseline.new.up
      assert_equal "Baseline safety fixture", connection.select_value("SELECT name FROM companies WHERE id = #{Integer(company_id)}")

      raise ActiveRecord::Rollback
    end
  end
end
