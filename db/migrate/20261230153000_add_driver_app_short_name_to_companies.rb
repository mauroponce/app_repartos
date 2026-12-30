class AddDriverAppShortNameToCompanies < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :driver_app_short_name, :string
  end
end
