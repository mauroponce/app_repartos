class DriverProfileLinkEvent < ApplicationRecord
  include TenantIntegrity
  include ImmutableRecord

  belongs_to :driver_profile
  belongs_to :user
  belongs_to :actor, class_name: "User"
  validate -> { %i[driver_profile user actor].each { |association| same_company(association) } }
end
