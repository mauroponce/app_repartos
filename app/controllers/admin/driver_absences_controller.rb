module Admin
  class DriverAbsencesController < BaseController
    def create
      absence = current_company.driver_absences.new(absence_params)
      if absence.save
        # Si se indicó cobertura, ofrecemos reasignación inmediata de rutas borrador/publicadas en ese rango
        if absence.replacement_driver.present? && ActiveModel::Type::Boolean.new.cast(params[:reassign_existing_routes])
          current_company.delivery_routes
            .where(driver_id: absence.driver_id, scheduled_date: absence.starts_on..absence.ends_on, status: %w[draft published])
            .find_each do |route|
              Planning::ReassignDriver.new(delivery_route: route, new_driver: absence.replacement_driver).call
            end
        end

        redirect_back fallback_location: admin_drivers_path, notice: "Ausencia registrada."
      else
        redirect_back fallback_location: admin_drivers_path, alert: absence.errors.full_messages.to_sentence
      end
    end

    def destroy
      absence = current_company.driver_absences.find(params[:id])
      absence.destroy!
      redirect_back fallback_location: admin_drivers_path, notice: "Ausencia eliminada."
    end

    private

    def absence_params
      params.require(:driver_absence).permit(:driver_id, :replacement_driver_id, :starts_on, :ends_on, :reason, :notes)
    end
  end
end
