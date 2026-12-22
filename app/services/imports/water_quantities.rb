module Imports
  module WaterQuantities
    def self.parse(extracted, enabled:)
      return [ {}, nil ] unless enabled

      values = {}
      %i[water_initial_20l water_initial_12l water_usual_20l water_usual_12l].each do |field|
        raw = extracted[field]
        values[field] = raw.blank? ? nil : Integer(raw.to_s, 10)
        if values[field]&.negative?
          return [ {}, "Las cantidades de agua deben ser enteros no negativos." ]
        end
      rescue ArgumentError
        return [ {}, "Las cantidades de agua deben ser enteros no negativos." ]
      end
      [ values, nil ]
    end
  end
end
