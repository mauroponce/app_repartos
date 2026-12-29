module ContainerBalances
  module Reconciliation
    def self.pending?(balance:, stop:)
      count_id = balance.last_physical_count_movement_id
      return false unless count_id

      count = WaterContainerMovement.find_by(id: count_id, company_id: balance.company_id,
        customer_id: balance.customer_id, returnable_container_type_id: balance.returnable_container_type_id)
      return false unless count

      # La jornada da un límite inferior confiable. La hora del teléfono no prueba
      # si el movimiento ya estaba incluido en el conteo físico del mismo día.
      stop.scheduled_date <= count.created_at.in_time_zone(stop.company.time_zone).to_date
    end
  end
end
