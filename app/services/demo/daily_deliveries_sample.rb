require "csv"

module Demo
  class DailyDeliveriesSample
    def self.generate!(company:, date:, path:)
      raise ArgumentError, "Sólo se permite la empresa demo." unless company.demo? && company.name == Commercial::NAME
      customers = company.customers.where.not(external_code: nil).order(:external_code).limit(150).to_a
      raise ArgumentError, "La demo necesita 150 clientes con código." unless customers.size == 150

      CSV.open(path, "w", col_sep: ";", encoding: "UTF-8") do |csv|
        csv << [ "Código entrega", "Código cliente", "Cliente", "Número remito", "Fecha entrega", "Bultos", "Importe a cobrar", "Observaciones" ]
        customers.each_with_index do |customer, index|
          day_code = "DEMO-#{date.strftime('%Y%m%d')}"
          code = index == 149 ? "#{day_code}-E001" : "#{day_code}-E#{format('%03d', index + 1)}"
          customer_code = index == 148 ? "CODIGO-A-REVISAR" : customer.external_code
          csv << [ code, customer_code, customer.name, "#{day_code}-R#{format('%04d', index + 1)}",
            date.strftime("%d/%m/%Y"), 1 + index % 5, 3_000 + index * 80,
            index % 13 == 0 ? "Llamar antes de descargar" : nil ]
        end
      end
      path
    end
  end
end
