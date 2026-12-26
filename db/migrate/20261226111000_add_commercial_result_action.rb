class AddCommercialResultAction < ActiveRecord::Migration[8.1]
  def change
    add_column :commercial_opportunities, :result_action, :string
    add_check_constraint :commercial_opportunities,
      "result_action IS NULL OR result_action IN ('create_order', 'create_sale')",
      name: "commercial_opportunities_valid_result_action"
  end
end
