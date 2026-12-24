class WaterImportLocation < ApplicationRecord
  belongs_to :company
  belongs_to :water_workbook_v2_import
  belongs_to :customer
  belongs_to :confirmed_by, class_name: "User", optional: true

  def self.address_for(customer)
    { "street" => customer.street, "street_number" => customer.street_number, "locality_id" => customer.locality_id }
  end
end
