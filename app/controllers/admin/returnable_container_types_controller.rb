module Admin
  class ReturnableContainerTypesController < BaseController
    before_action :require_water_profile!
    before_action :set_container, only: %i[edit update]

    def index
      @containers = current_company.returnable_container_types.order(:name)
      @container = current_company.returnable_container_types.new
    end

    def create
      @container = current_company.returnable_container_types.new(container_params)
      return redirect_to admin_returnable_container_types_path, notice: "Envase creado." if @container.save

      @containers = current_company.returnable_container_types.order(:name)
      render :index, status: :unprocessable_entity
    end

    def edit; end

    def update
      return redirect_to admin_returnable_container_types_path, notice: "Envase actualizado." if @container.update(container_params)

      render :edit, status: :unprocessable_entity
    end

    private

    def set_container
      @container = current_company.returnable_container_types.find(params[:id])
    end

    def container_params
      params.require(:returnable_container_type).permit(:name)
    end
  end
end
