require "csv"

module Admin
  class DeliveryImportsController < BaseController
    before_action :require_remitos!
    MAX_BYTES = 5.megabytes
    EDITABLE_FIELDS = %w[external_code customer_code customer_name remito_number scheduled_date packages_count weight_kg amount_to_collect notes window_start window_end].freeze

    def index
      @imports = current_company.delivery_imports.order(created_at: :desc).limit(30)
    end

    def new
      @imports = current_company.delivery_imports.order(created_at: :desc).limit(10)
    end

    def create
      file = params[:file]
      if file.blank? || file.size > MAX_BYTES
        redirect_to new_admin_delivery_import_path, alert: "Elegí un CSV/XLSX de hasta 5 MB."
        return
      end
      parser = Imports::ParseDeliveries.new(io: file.tempfile, filename: file.original_filename)
      parsed = parser.call
      raise ArgumentError, "La planilla no tiene entregas." if parsed.empty?
      batch = nil
      current_company.with_lock do
        batch = current_company.delivery_imports.create!(uploaded_by: current_user,
          filename: file.original_filename.to_s.truncate(180), total_rows: parsed.size,
          ignored_headers: parser.ignored_headers)
        parsed.each do |entry|
          batch.rows.create!(company: current_company, row_number: entry[:row_number], data: entry[:data])
        end
        Imports::ReviewDeliveries.new(batch: batch).call
      end
      redirect_to admin_delivery_import_path(batch), notice: "Revisá #{parsed.size} fila(s) antes de confirmar."
    rescue ArgumentError => error
      redirect_to new_admin_delivery_import_path, alert: error.message
    end

    def show
      @batch = current_company.delivery_imports.find(params[:id])
      @counts = @batch.rows.group(:status).count
      @missing_customer_count = @batch.rows.where(status: "invalid").where("message LIKE ?", "Cliente no encontrado%").count
      @page = [ params[:page].to_i, 1 ].max
      @rows = @batch.rows.includes(:customer).order(:row_number).limit(50).offset((@page - 1) * 50)
      @customers = current_company.customers.active.order(:name).pluck(:name, :external_code, :id)
    end

    def update_row
      current_company.with_lock do
        batch = current_company.delivery_imports.find(params[:id])
        raise ArgumentError, "El lote ya fue confirmado." unless batch.status == "review"
        row = batch.rows.find(params[:row_id])
        edits = params.fetch(:row, {}).permit(:customer_id, :excluded, :update_existing, data: EDITABLE_FIELDS)
        selected = edits[:customer_id].present? ? current_company.customers.active.find_by(id: edits[:customer_id]) : nil
        raise ArgumentError, "Cliente no disponible para esta empresa." if edits[:customer_id].present? && !selected
        attrs = { data: row.data.merge((edits[:data] || {}).to_h) }
        attrs[:customer] = selected if edits.key?(:customer_id)
        attrs[:excluded] = edits[:excluded] == "1" if edits.key?(:excluded)
        attrs[:update_existing] = edits[:update_existing] == "1" if edits.key?(:update_existing)
        row.update!(attrs)
        Imports::ReviewDeliveries.new(batch: batch).call
      end
      redirect_to admin_delivery_import_path(params[:id], page: params[:page]), notice: "Fila actualizada."
    rescue ArgumentError => error
      redirect_to admin_delivery_import_path(params[:id], page: params[:page]), alert: error.message
    end

    def commit
      batch = current_company.delivery_imports.find(params[:id])
      result = Imports::CommitDeliveries.new(batch: batch).call
      first_row = batch.rows.where(status: "created").order(:row_number).first || batch.rows.order(:row_number).first
      date = Imports::ReviewDeliveries.new(batch: batch).date_for(first_row.data["scheduled_date"]) || Date.current
      redirect_to admin_deliveries_path(date: date),
        notice: "Importación confirmada: #{result[:created]} nuevas, #{result[:updated]} actualizadas y #{result[:duplicates]} repetidas."
    rescue Imports::CommitDeliveries::UnresolvedRows, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => error
      redirect_to admin_delivery_import_path(params[:id]), alert: "No se importó ninguna entrega: #{error.message}"
    rescue ActiveRecord::StatementInvalid
      redirect_to admin_delivery_import_path(params[:id]), alert: "No se importó ninguna entrega. Revisá identidades duplicadas o datos inválidos y volvé a confirmar."
    end

    def template
      headers = [ "Código entrega", "Código cliente", "Cliente", "Número remito", "Fecha entrega", "Bultos", "Peso kg", "Importe a cobrar", "Observaciones", "Ventana desde", "Ventana hasta" ]
      send_data "\uFEFF#{CSV.generate(col_sep: ";", encoding: "UTF-8") { |csv| csv << headers }}",
        filename: "plantilla_entregas.csv", type: "text/csv; charset=utf-8"
    end
  end
end
