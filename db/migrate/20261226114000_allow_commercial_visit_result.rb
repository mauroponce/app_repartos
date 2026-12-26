class AllowCommercialVisitResult < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :commercial_opportunities, name: "commercial_opportunities_valid_result_action"
    add_check_constraint :commercial_opportunities,
      "result_action IS NULL OR result_action IN ('create_order', 'create_sale', 'close_stop')",
      name: "commercial_opportunities_valid_result_action"
  end
end
