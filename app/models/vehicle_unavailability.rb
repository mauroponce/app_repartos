class VehicleUnavailability < ApplicationRecord
  include TenantIntegrity

  belongs_to :vehicle

  validates :on_date, presence: true, uniqueness: { scope: [ :company_id, :vehicle_id ] }
  validate -> { same_company(:vehicle) }
end
