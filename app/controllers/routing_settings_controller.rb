class RoutingSettingsController < ManagementController
  layout "admin_v2", only: %i[update]
  before_action -> { response.headers["Cache-Control"] = "no-store" }
  def edit
    redirect_to edit_company_settings_path
  end

  def update
    @company = Current.company
    @company.with_lock do
      @company.update!(params.expect(company: [ :depot_latitude, :depot_longitude, :routing_departure,
        :routing_return_to_depot, :routing_preferred_tolerance, :routing_service_minutes,
        :routing_workday_minutes, :vehicles_enabled, :capacity_control_enabled,
        :work_schedule_enabled, :reload_minutes, :country_code ]))
    end
    redirect_to edit_company_settings_path, notice: "Configuración de rutas actualizada.", status: :see_other
  rescue ActiveRecord::RecordInvalid
    @v2_page = :settings
    render "company_settings/edit", status: :unprocessable_entity
  end
end
