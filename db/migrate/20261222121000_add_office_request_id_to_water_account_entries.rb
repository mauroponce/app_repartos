class AddOfficeRequestIdToWaterAccountEntries < ActiveRecord::Migration[8.1]
  def change
    add_column :water_account_entries, :office_request_id, :uuid
    add_index :water_account_entries, :office_request_id, unique: true,
      where: "office_request_id IS NOT NULL"
  end
end
