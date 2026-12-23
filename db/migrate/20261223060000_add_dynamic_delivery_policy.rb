class AddDynamicDeliveryPolicy < ActiveRecord::Migration[8.1]
  def change
    add_column :companies, :dynamic_delivery_enabled, :boolean, null: false, default: false
    add_column :stops, :dynamic_delivery_required, :boolean, null: false, default: false
    add_check_constraint :companies, "NOT dynamic_delivery_enabled OR business_type = 'water_delivery'", name: 'companies_dynamic_delivery_water_only'
  end
end
