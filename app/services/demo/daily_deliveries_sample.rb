require "csv"

module Demo
  class DailyDeliveriesSample
    def self.generate!(company:, date:, path:)
      raise ArgumentError, "Sólo se permite una empresa demo autorizada." unless Commercial.demo_company?(company)
      profile = Commercial::PROFILES.values.find { |item| item[:name] == company.name }
      count = profile.fetch(:customers)
      customers = company.customers.where.not(external_code: nil).order(:external_code).limit(count).to_a
      raise ArgumentError, "La demo necesita #{count} clientes con código." unless customers.size == count
      water = company.name == Commercial::WATER_NAME

      CSV.open(path, "w", col_sep: ";", encoding: "UTF-8") do |csv|
        header = [ "Código entrega", "Código cliente", "Cliente", "Número remito", "Fecha entrega", "Bultos", "Importe a cobrar", "Observaciones" ]
        header.insert(6, "Peso kg") if water
        csv << header
        customers.each_with_index do |customer, index|
          day_code = "DEMO-#{date.strftime('%Y%m%d')}"
          code = index == count - 1 ? "#{day_code}-E001" : "#{day_code}-E#{format('%03d', index + 1)}"
          customer_code = index == count - 2 ? "CODIGO-A-REVISAR" : customer.external_code
          goods, packages, weight, amount = Commercial.water_delivery(index)
          row = [ code, customer_code, customer.name, "#{day_code}-R#{format('%04d', index + 1)}",
            date.strftime("%d/%m/%Y"), water ? packages : 1 + index % 5, water ? amount : 3_000 + index * 80,
            water ? "#{goods}; retirar envases vacíos si están disponibles" : (index % 13 == 0 ? "Llamar antes de descargar" : nil) ]
          row.insert(6, weight) if water
          csv << row
        end
      end
      path
    end
  end
end
