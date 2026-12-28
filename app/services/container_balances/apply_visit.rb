module ContainerBalances
  class ApplyVisit
    class InvalidVisit < StandardError; end

    def self.call(stop:, returns:, actor:, sync_operation: nil)
      company = stop.company
      unless company.water_delivery? && actor && actor.company_id == company.id &&
          (actor.admin? || (actor.driver? && stop.delivery_route&.driver_id == actor.id && sync_operation&.user_id == actor.id))
        raise InvalidVisit, "La visita no corresponde al usuario o a la empresa."
      end
      lines = stop.stop_product_lines.where(operational: true).includes(:returnable_container_type, :product).to_a
      ContainerBalances::VisitQuantities.call(company: company, lines: lines, returns: returns)
    rescue ContainerBalances::VisitQuantities::InvalidVisit => e
      raise InvalidVisit, e.message
    end
  end
end
