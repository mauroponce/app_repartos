class AddUsualDriverAndOrderToCustomerSchedules < ActiveRecord::Migration[8.1]
  def change
    add_reference :customer_schedules, :usual_driver, foreign_key: { to_table: :users }, index: true
    add_column :customer_schedules, :usual_order, :integer
    add_check_constraint :customer_schedules, "usual_order IS NULL OR usual_order > 0", name: "customer_schedules_usual_order_positive"
  end
end
