module Products
  class HistoricalCatalog
    def self.seed!(company)
      [ 20, 12 ].each_with_index do |size, position|
        key = "water_#{size}l"
        container = company.returnable_container_types.find_or_create_by!(historical_key: key) do |record|
          record.name = "Bidón de #{size} L"
        end
        company.products.find_or_create_by!(historical_key: key) do |product|
          product.assign_attributes(name: "Bidón de agua de #{size} L", price: company.public_send("water_price_#{size}l"),
            active: company.public_send("water_#{size}l_enabled"), position: position, returnable_container_type: container)
        end
      end
    end

    def self.sync!(company)
      [ 20, 12 ].each do |size|
        company.products.where(historical_key: "water_#{size}l").update_all(
          price: company.public_send("water_price_#{size}l"), active: company.public_send("water_#{size}l_enabled"), updated_at: Time.current
        )
      end
    end
  end
end
