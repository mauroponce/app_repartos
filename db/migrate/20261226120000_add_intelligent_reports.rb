class AddIntelligentReports < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :report_email_enabled, :boolean, default: false, null: false
    add_column :companies, :report_email_frequency, :string, default: "daily", null: false
    add_column :companies, :report_email_hour, :integer, default: 19, null: false
    add_column :companies, :report_email_days, :jsonb, default: [ 1, 2, 3, 4, 5, 6, 7 ], null: false
    add_column :companies, :report_email_recipients, :jsonb, default: [], null: false
    add_check_constraint :companies, "report_email_frequency IN ('daily', 'weekly')", name: "companies_report_frequency_valid"
    add_check_constraint :companies, "report_email_hour BETWEEN 0 AND 23", name: "companies_report_hour_valid"

    create_table :intelligent_reports do |t|
      t.references :company, null: false, foreign_key: true
      t.string :period_kind, null: false
      t.date :period_start, null: false
      t.date :period_end, null: false
      t.jsonb :snapshot, default: {}, null: false
      t.datetime :generated_at
      t.datetime :send_attempted_at
      t.datetime :sent_at
      t.timestamps
      t.index [ :company_id, :period_kind, :period_start ], unique: true, name: "index_intelligent_reports_unique_period"
      t.check_constraint "period_kind IN ('daily', 'weekly')", name: "intelligent_reports_valid_kind"
    end
  end
end
