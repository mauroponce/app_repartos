module Planning
  class PublicationReadiness
    def initialize(routes)
      @routes = routes
    end

    def errors_by_route
      errors = @routes.index_with(&:publication_errors)
      candidates = @routes.select { |route| errors[route].empty? }
      { driver_id: "El repartidor figura en más de un recorrido de la jornada" }.each do |attribute, message|
        candidates.group_by { |route| route.public_send(attribute) }.each do |id, routes|
          routes.each { |route| errors[route] << message } if id.present? && routes.size > 1
        end
      end
      errors
    end
  end
end
