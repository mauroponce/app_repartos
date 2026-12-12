class AddCommercialContractDatesToPlatformProspects < ActiveRecord::Migration[8.1]
  def change
    add_column :platform_prospects, :contracted_on, :date
    add_column :platform_prospects, :cancelled_on, :date
    add_column :platform_prospects, :cancellation_reason, :text
  end
end
