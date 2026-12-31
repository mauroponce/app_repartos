class AddVisitAddressContextToStops < ActiveRecord::Migration[8.1]
  def up
    add_column :stops, :province_snapshot, :string
    add_column :stops, :address_details_snapshot, :string
    execute <<~SQL
      UPDATE stops AS s SET province_snapshot = l.province_name,
        address_details_snapshot = c.address_details
      FROM customers AS c JOIN localities AS l ON l.id = c.locality_id
      WHERE s.customer_id = c.id AND s.status <> 'pending'
    SQL
  end

  def down
    remove_column :stops, :province_snapshot
    remove_column :stops, :address_details_snapshot
  end
end
