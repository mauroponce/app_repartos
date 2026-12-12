module Platform
  class ProspectImportsController < BaseController
    before_action :set_import, only: %i[show update confirm]

    def new
    end

    def create
      batch = PlatformProspectImporter.read(params[:file], admin: Current.platform_session.platform_admin)
      redirect_to platform_prospect_import_path(batch), status: :see_other
    rescue ArgumentError, CSV::MalformedCSVError, Encoding::InvalidByteSequenceError, Roo::FileNotFound, Zip::Error => error
      redirect_to new_platform_prospect_import_path, alert: error.message, status: :see_other
    end

    def show
      @page = [ params[:page].to_i, 1 ].max
      @row_scope = @import.rows
      @row_scope = @row_scope.where(state: params[:state]) if params[:state].in?(%w[new existing ambiguous error created])
      @rows = @row_scope.order(:number).limit(100).offset((@page - 1) * 100)
    end

    def update
      PlatformProspectImporter.prepare(@import, params.fetch(:mapping, {}))
      redirect_to platform_prospect_import_path(@import), notice: "Revisión preparada. Confirmá para guardar.", status: :see_other
    rescue ArgumentError => error
      redirect_to platform_prospect_import_path(@import), alert: error.message, status: :see_other
    end

    def confirm
      PlatformProspectImporter.confirm(@import)
      redirect_to platform_prospect_import_path(@import), notice: "Importación confirmada.", status: :see_other
    rescue ArgumentError => error
      redirect_to platform_prospect_import_path(@import), alert: error.message, status: :see_other
    end

    private

    def set_import = @import = PlatformProspectImport.find(params[:id])
  end
end
