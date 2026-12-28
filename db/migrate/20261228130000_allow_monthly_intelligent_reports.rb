class AllowMonthlyIntelligentReports < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :intelligent_reports, name: "intelligent_reports_valid_kind"
    add_check_constraint :intelligent_reports, "period_kind IN ('daily', 'weekly', 'monthly')", name: "intelligent_reports_valid_kind"
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Existen informes mensuales" if select_value("SELECT 1 FROM intelligent_reports WHERE period_kind = 'monthly' LIMIT 1")

    remove_check_constraint :intelligent_reports, name: "intelligent_reports_valid_kind"
    add_check_constraint :intelligent_reports, "period_kind IN ('daily', 'weekly')", name: "intelligent_reports_valid_kind"
  end
end
