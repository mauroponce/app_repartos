class AddContainerNoteToCustomers < ActiveRecord::Migration[8.1]
  def change
    add_column :customers, :container_note, :text
  end
end
