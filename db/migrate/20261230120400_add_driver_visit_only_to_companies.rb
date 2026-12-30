class AddDriverVisitOnlyToCompanies < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :driver_visit_only, :boolean, default: false, null: false
  end
end
