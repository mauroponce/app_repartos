class RemoveCompanySupportAuthorization < ActiveRecord::Migration[8.1]
  def up
    remove_reference :companies, :support_authorized_by, foreign_key: { to_table: :users }
    remove_column :companies, :support_allowed_until, :datetime
  end

  def down
    add_column :companies, :support_allowed_until, :datetime
    add_reference :companies, :support_authorized_by, foreign_key: { to_table: :users }
  end
end
