module Imports
  module WaterOpeningAmounts
    FIELDS = %i[water_opening_debt water_opening_credit].freeze

    def self.parse(extracted, enabled:)
      return [ {}, nil ] unless enabled

      values = FIELDS.to_h { |field| [ field, parse_amount(extracted[field]) ] }
      if values.values.compact.count(&:positive?) > 1
        return [ {}, "La fila no puede tener deuda y saldo a favor iniciales al mismo tiempo." ]
      end
      [ values, nil ]
    rescue ArgumentError
      [ {}, "Revisá el saldo monetario inicial: usá un importe positivo con hasta dos decimales; 1.234 sin centavos es ambiguo." ]
    end

    def self.parse_amount(raw)
      return nil if raw.blank?

      text = raw.to_s.strip.delete("$ \u00A0")
      raise ArgumentError if text.start_with?("-") || text.match?(/\A\d{1,3}\.\d{3}\z/)

      normalized = if text.match?(/\A\d{1,3}(?:\.\d{3})+,\d{1,2}\z/)
        text.delete(".").tr(",", ".")
      elsif text.match?(/\A\d+(?:,\d{1,2})?\z/)
        text.tr(",", ".")
      elsif text.match?(/\A\d+\.\d{1,2}\z/)
        text
      else
        raise ArgumentError
      end
      BigDecimal(normalized)
    end
    private_class_method :parse_amount
  end
end
