class AddVisitLocationSnapshotToStops < ActiveRecord::Migration[8.1]
  def up
    add_column :stops, :address_snapshot, :string
    add_column :stops, :latitude_snapshot, :decimal, precision: 10, scale: 7
    add_column :stops, :longitude_snapshot, :decimal, precision: 10, scale: 7
    add_column :stops, :location_status_snapshot, :string
    add_column :stops, :location_precision_snapshot, :string

    execute <<~SQL
      UPDATE stops AS s SET
        address_snapshot = CONCAT_WS(', ', CONCAT_WS(' ', c.street, NULLIF(c.street_number, '')), l.name),
        latitude_snapshot = c.latitude,
        longitude_snapshot = c.longitude,
        location_status_snapshot = c.location_status,
        location_precision_snapshot = c.location_precision
      FROM customers AS c JOIN localities AS l ON l.id = c.locality_id
      WHERE s.customer_id = c.id AND s.status <> 'pending'
    SQL
  end

  def down
    remove_column :stops, :address_snapshot
    remove_column :stops, :latitude_snapshot
    remove_column :stops, :longitude_snapshot
    remove_column :stops, :location_status_snapshot
    remove_column :stops, :location_precision_snapshot
  end
end
