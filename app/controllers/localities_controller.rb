class LocalitiesController < ApplicationController
  # Catálogo geográfico oficial (Georef AR); no depende de la empresa activa.
  def index
    localities = Locality.for_province(params[:province].to_s)
    render json: localities.map { |loc| { id: loc.id, name: loc.name, label: loc.label } }
  end
end
