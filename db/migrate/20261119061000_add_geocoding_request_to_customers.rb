class AddGeocodingRequestToCustomers < ActiveRecord::Migration[8.1]
  def change
    add_column :customers, :geocoding_requested_at, :datetime
    add_index :customers, [ :geocoding_requested_at, :geocoding_checked_at ], where: "geocoding_requested_at IS NOT NULL", name: "customers_pending_geocode"
  end
end
