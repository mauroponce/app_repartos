require "csv"
require "digest"

module SuperAdmin
  class WaterWorkbookV2ImportsController < BaseController
    class InvalidFile < StandardError; end

    SECTIONS = {
      "clients" => "Clientes", "products" => "Productos", "container_types" => "Tipos de envase",
      "consumptions" => "Consumos habituales", "special_prices" => "Precios especiales",
      "monetary_openings" => "Aperturas monetarias", "container_openings" => "Aperturas de envases",
      "routes" => "Recorridos", "warnings" => "Advertencias", "errors" => "Errores bloqueantes"
    }.freeze
    PAGE_SIZE = 25

    before_action :reject_impersonation
    before_action :set_company
    before_action :set_draft, only: %i[show errors review confirm]
    before_action { response.headers["Cache-Control"] = "no-store" }
    around_action :silence_import_data
    rescue_from InvalidFile, ActiveStorage::IntegrityError, with: :invalid_file

    def index
      imports = WaterWorkbookV2Import.where(company: @company)
      @history_pages = [ (imports.count.to_f / PAGE_SIZE).ceil, 1 ].max
      requested_page = params[:page].is_a?(String) ? params[:page].to_i : 1
      @history_page = requested_page.clamp(1, @history_pages)
      @imports = imports.includes(:actor).order(confirmed_at: :desc, id: :desc).limit(PAGE_SIZE).offset((@history_page - 1) * PAGE_SIZE)
      drafts = WaterWorkbookV2Draft.where(company: @company, actor: current_user, status: "review").where("expires_at > ?", Time.current)
      @draft_pages = [ (drafts.count.to_f / PAGE_SIZE).ceil, 1 ].max
      requested_draft_page = params[:draft_page].is_a?(String) ? params[:draft_page].to_i : 1
      @draft_page = requested_draft_page.clamp(1, @draft_pages)
      @drafts = drafts.order(created_at: :desc, id: :desc).limit(PAGE_SIZE).offset((@draft_page - 1) * PAGE_SIZE)
    end

    def new
    end

    def template
      send_file Rails.root.join("app/assets/templates/plantilla_importacion_agua_v2.xlsx"),
        filename: "plantilla_importacion_agua_v2.xlsx", type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", disposition: "attachment"
    end

    def instructions
      send_file Rails.root.join("docs/plantilla_importacion_agua_v2.md"), filename: "instrucciones_importacion_agua_v2.md", type: "text/markdown", disposition: "attachment"
    end

    def create
      file = params[:source_file]
      unless file.is_a?(ActionDispatch::Http::UploadedFile) && File.extname(file.original_filename).downcase == ".xlsx" && file.size.positive? && file.size <= Imports::ParseWaterWorkbookV2::MAX_FILE_SIZE
        return redirect_to new_super_admin_company_water_workbook_v2_import_path(@company), alert: "Seleccioná un archivo XLSX de hasta 5 MB."
      end

      parsed = Imports::ParseWaterWorkbookV2.new(io: file.tempfile).call
      file.tempfile.rewind
      draft = WaterWorkbookV2Draft.create!(company: @company, actor: current_user, import_key: SecureRandom.uuid,
        file_digest: Digest::SHA256.file(file.tempfile.path).hexdigest, reference_date: Date.current, expires_at: 7.days.from_now)
      draft.source_file.attach(io: file.tempfile, filename: "planilla.xlsx", content_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
      store_review(draft, parsed)
      redirect_to super_admin_company_water_workbook_v2_import_path(@company, draft), notice: "Archivo validado. Revisá los resultados."
    rescue ArgumentError => error
      path = draft ? super_admin_company_water_workbook_v2_import_path(@company, draft) : new_super_admin_company_water_workbook_v2_import_path(@company)
      redirect_to path, alert: error.message
    end

    def show
      return redirect_to result_super_admin_company_water_workbook_v2_imports_path(@company, audit_id: @draft.water_workbook_v2_import_id) if @draft.status == "completed"

      @preview = preview_for(@draft)
      @review_localities = @company.service_localities.index_by(&:id)
      @review_drivers = @company.drivers.index_by(&:id)
      @review_containers = @company.returnable_container_types.index_by(&:id)
      @stale = @draft.review_digest != preview_digest(@preview)
      @section_rows = { "clients" => @preview.clients, "products" => @preview.products, "container_types" => @preview.container_types,
        "consumptions" => @preview.consumptions, "special_prices" => @preview.special_prices,
        "monetary_openings" => @preview.monetary_openings.select { |row| row[:effective][:known] || row[:action] == :conflict },
        "container_openings" => @preview.container_openings.select { |row| row[:effective][:known] || row[:action] == :conflict },
        "routes" => @preview.routes, "warnings" => @preview.warnings, "errors" => @preview.errors }
      @section = params[:section].is_a?(String) && SECTIONS.key?(params[:section]) ? params[:section] : "clients"
      rows = @section_rows.fetch(@section)
      @page = [ params[:page].is_a?(String) ? params[:page].to_i : 1, 1 ].max
      @pages = [ (rows.size.to_f / PAGE_SIZE).ceil, 1 ].max
      @page = [ @page, @pages ].min
      @rows = rows.slice((@page - 1) * PAGE_SIZE, PAGE_SIZE) || []
      if @preview.valid? && !@stale && @draft.approval_reference.present?
        session[:water_v2_review] = { "draft_id" => @draft.id, "digest" => @draft.review_digest, "session_id" => Current.session.id }
      end
    end

    def errors
      preview = preview_for(@draft)
      csv = CSV.generate(force_quotes: true) do |out|
        out << [ "Hoja", "Fila", "Columna", "Valor recibido", "Motivo" ]
        preview.errors.each { |error| out << %i[sheet row column value message].map { |key| csv_safe(error[key]) } }
      end
      send_data "\uFEFF#{csv}", filename: "errores_importacion_agua_v2.csv", type: "text/csv; charset=utf-8", disposition: "attachment"
    end

    def review
      @draft.with_lock do
        raise InvalidFile, "El lote ya fue confirmado." unless @draft.status == "review" && !@draft.expired?
        with_parsed(@draft) { |parsed| store_review(@draft, parsed) }
      end
      redirect_to super_admin_company_water_workbook_v2_import_path(@company, @draft), notice: "Revisión actualizada."
    rescue ArgumentError => error
      redirect_to super_admin_company_water_workbook_v2_import_path(@company, @draft), alert: error.message
    end

    def confirm
      audit = @draft.with_lock do
        raise InvalidFile, "El lote venció; cargá nuevamente el archivo." if @draft.expired?
        if @draft.status == "completed"
          @draft.water_workbook_v2_import
        else
          raise InvalidFile, "La revisión tiene errores o debe actualizarse." if @draft.approval_reference.blank?
          seen = session[:water_v2_review]
          unless seen.is_a?(Hash) && seen["draft_id"] == @draft.id && seen["digest"] == @draft.review_digest && seen["session_id"] == Current.session.id
            raise InvalidFile, "Abrí y revisá los resultados antes de confirmar."
          end
          with_parsed(@draft) do |parsed|
            preview = Imports::ReviewWaterWorkbookV2.new(company: @company, parsed: parsed, reference_date: @draft.reference_date).call
            unless preview.valid? && preview_digest(preview) == @draft.review_digest
              raise Imports::CommitWaterWorkbookV2::InvalidApproval, "La información cambió desde la revisión; revisá nuevamente el archivo."
            end
            result = Imports::CommitWaterWorkbookV2.new(company: @company, parsed: parsed, actor: current_user,
              import_key: @draft.import_key, approval_reference: @draft.approval_reference).call
            @draft.update!(status: "completed", water_workbook_v2_import: result)
            result
          end
        end
      end
      redirect_to result_super_admin_company_water_workbook_v2_imports_path(@company, audit_id: audit.id), notice: "Importación completada."
    rescue Imports::CommitWaterWorkbookV2::InvalidApproval, Imports::CommitWaterWorkbookV2::InvalidImport, ArgumentError => error
      redirect_to super_admin_company_water_workbook_v2_import_path(@company, @draft), alert: error.message
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::InvalidForeignKey
      redirect_to super_admin_company_water_workbook_v2_import_path(@company, @draft), alert: "No se pudo confirmar la importación. Revisá nuevamente los datos."
    end

    def result
      @audit = WaterWorkbookV2Import.where(company: @company).includes(:actor).find(params[:audit_id])
    end

    private

    def silence_import_data(&block)
      Rails.logger.silence(Logger::WARN, &block)
    end

    def reject_impersonation
      head :forbidden if impersonating? || session[:support_access_id].present?
    end

    def set_company
      @company = Company.find(params[:company_id])
      raise ActiveRecord::RecordNotFound unless @company.water_delivery?
    end

    def set_draft
      @draft = WaterWorkbookV2Draft.where(company: @company, actor: current_user).find(params[:id])
      raise ActiveRecord::RecordNotFound if @draft.expired?
    end

    def store_review(draft, parsed)
      preview = Imports::ReviewWaterWorkbookV2.new(company: @company, parsed: parsed, reference_date: draft.reference_date).call
      approval = Imports::ApproveWaterWorkbookV2.new(company: @company, parsed: parsed, actor: current_user, reference_date: draft.reference_date).call if preview.valid?
      preview = approval.preview if approval
      draft.update!(review_digest: preview_digest(preview), approval_reference: approval&.reference)
    end

    def with_parsed(draft)
      raise InvalidFile, "El archivo temporal ya no está disponible." unless draft.source_file.attached?
      draft.source_file.open do |file|
        raise InvalidFile, "El archivo cambió; volvé a cargarlo." unless ActiveSupport::SecurityUtils.secure_compare(Digest::SHA256.file(file.path).hexdigest, draft.file_digest)
        yield Imports::ParseWaterWorkbookV2.new(io: file).call
      end
    rescue ActiveStorage::FileNotFoundError
      raise InvalidFile, "El archivo temporal ya no está disponible."
    end

    def preview_for(draft)
      with_parsed(draft) { |parsed| Imports::ReviewWaterWorkbookV2.new(company: @company, parsed: parsed, reference_date: draft.reference_date).call }
    end

    def preview_digest(preview)
      Imports::ApproveWaterWorkbookV2.digest(preview.to_h)
    end

    def csv_safe(value)
      text = value.to_s
      text.match?(/\A(?:[\t\r\n]|[[:space:]\x00-\x1f]*[=+\-@])/) ? "'#{text}" : text
    end

    def invalid_file(error)
      message = error.is_a?(InvalidFile) ? error.message : "No se pudo verificar el archivo temporal; cargalo nuevamente."
      redirect_to super_admin_company_water_workbook_v2_imports_path(@company), alert: message
    end
  end
end
