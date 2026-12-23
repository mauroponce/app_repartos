module ContainerBalances
  class VisitQuantities
    class InvalidVisit < StandardError; end

    def self.call(company:, lines:, returns:)
      totals = Hash.new { |hash, key| hash[key] = { delivered: 0, returned: 0 } }
      lines.each do |line|
        raise InvalidVisit, "Línea ajena a la empresa." unless line.company_id == company.id
        delivered = line.delivered_quantity
        raise InvalidVisit, "Cantidad entregada inválida." unless delivered.is_a?(Integer) && delivered.between?(0, 2_147_483_647)
        next if delivered.zero?
        raise InvalidVisit, "La visita no tiene configuración de envases confirmada." unless line.container_snapshot_known?
        if line.product&.historical_key.present? &&
            (line.returnable_container_type&.historical_key != line.product.historical_key || line.containers_per_unit != 1)
          raise InvalidVisit, "La configuración histórica de envases no coincide con la visita."
        end
        next if line.returnable_container_type_id.nil?
        raise InvalidVisit, "Tipo de envase ajeno a la empresa." unless line.company_id == company.id && line.returnable_container_type&.company_id == company.id
        factor = line.containers_per_unit
        raise InvalidVisit, "Factor de envases inválido." unless factor.is_a?(Integer) && factor.positive?
        totals[line.returnable_container_type_id][:delivered] += delivered * factor
      end
      returns.each do |type_id, raw|
        type = company.returnable_container_types.find_by(id: type_id)
        raise InvalidVisit, "Tipo de envase ajeno a la empresa." unless type
        value = Integer(raw.to_s, 10)
        raise InvalidVisit, "La devolución debe ser un entero no negativo." unless value.between?(0, 2_147_483_647)
        totals[type.id][:returned] += value
      rescue ArgumentError, TypeError
        raise InvalidVisit, "La devolución debe ser un entero no negativo."
      end
      totals.each_value do |values|
        raise InvalidVisit, "La cantidad de envases es demasiado grande." if values.values.any? { |value| value > 2_147_483_647 }
      end
      totals
    end
  end
end
