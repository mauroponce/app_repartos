class AddContractedPriceToPlatformProspects < ActiveRecord::Migration[8.1]
  def change
    add_column :platform_prospects, :contracted_monthly_price, :decimal, precision: 12, scale: 2
    add_column :platform_prospects, :contracted_currency, :string
  end
end
