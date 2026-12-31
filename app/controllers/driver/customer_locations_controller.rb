module Driver
  class CustomerLocationsController < BaseController
    def create
      return head :forbidden unless current_company.water_delivery? && current_company.driver_customer_creation_enabled?
      locality = current_company.service_localities.find_by(id: params[:locality_id])
      if params[:street].blank? || !locality
        return render json: { error: "Completá domicilio y localidad antes de buscar." }, status: :unprocessable_entity
      end
      client = Geocoding::LocationiqClient.new
      return render json: { error: "El buscador de domicilios no está disponible." }, status: :service_unavailable unless client.configured?

      candidates = client.search_address(street: params[:street], street_number: params[:street_number],
        locality: locality, limit: 3)
      render json: { candidates: Geocoding::CandidateSelection.display(candidates).map(&:to_h) }
    end
  end
end
