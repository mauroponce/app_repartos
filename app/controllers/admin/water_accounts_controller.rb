require "csv"

module Admin
  class WaterAccountsController < BaseController
    include ActiveStorage::SetCurrent

    before_action :require_water_profile!

    def index
      @query = params[:q].to_s.strip
      @query = "" if @query.length < 3
      @filter = params[:filter].to_s
      @sort = params[:sort] == "debt" ? "debt" : "name"
      all_customers = current_company.customers.includes(:usual_driver, :locality).order(:name, :id).to_a
      ids = all_customers.map(&:id)
      @balances = current_company.water_account_entries.where(customer_id: ids).group(:customer_id).sum(:amount)
      @pending = current_company.water_payments.where(customer_id: ids, method: "transfer", status: "pending").group(:customer_id).sum(:amount)
      @last_payments = current_company.water_payments.where(customer_id: ids, status: "confirmed").group(:customer_id).maximum(:received_at)
      known = all_customers.select(&:water_account_opening_known?)
      @total_debt = known.sum { |customer| [@balances.fetch(customer.id, 0).to_d, 0.to_d].max }
      @debt_count = known.count { |customer| @balances.fetch(customer.id, 0).to_d.positive? }
      @total_credit = known.sum { |customer| [-@balances.fetch(customer.id, 0).to_d, 0.to_d].max }
      @unconfirmed_count = all_customers.count { |customer| !customer.water_account_opening_known? || @pending.fetch(customer.id, 0).to_d.positive? }
      @collected_this_month = current_company.water_payments.where(status: "confirmed", received_at: Time.current.beginning_of_month..Time.current.end_of_month).sum(:amount)
      @usual_driver_id = params[:usual_driver_id].to_s
      @customers = all_customers
      if @query.present?
        matching_ids = current_company.customers.search(@query).pluck(:id).to_set
        @customers = @customers.select { |customer| matching_ids.include?(customer.id) }
      end
      @customers.select! { |customer| customer.usual_driver_id.to_s == @usual_driver_id } if @usual_driver_id.present?
      @customers.select! do |customer|
        balance = @balances.fetch(customer.id, 0).to_d
        case @filter
        when "debt" then customer.water_account_opening_known? && balance.positive?
        when "credit" then customer.water_account_opening_known? && balance.negative?
        when "current" then customer.water_account_opening_known? && balance.zero? && @pending.fetch(customer.id, 0).to_d.zero?
        when "pending" then !customer.water_account_opening_known? || @pending.fetch(customer.id, 0).to_d.positive?
        else true
        end
      end
      @customers.sort_by! { |customer| [-[@balances.fetch(customer.id, 0).to_d, 0.to_d].max, customer.name.downcase, customer.id] } if @sort == "debt"
    end

    def show
      @customer = current_company.customers.find(params[:customer_id])
      @account_balance = @customer.water_account_balance
      @pending_amount = @customer.water_pending_transfers
      @account_status_label = if !@customer.water_account_opening_known?
        "Saldo pendiente de confirmar"
      elsif @account_balance.positive?
        "Deuda pendiente"
      elsif @account_balance.negative?
        "Saldo a favor"
      else
        "Cuenta al día"
      end
      @entries = @customer.water_account_entries.includes(:stop, :actor, payment: { receipt_attachment: :blob }).order(id: :desc).limit(100).to_a
      running = @account_balance
      @running_balances = @entries.to_h do |entry|
        balance_after = running
        running -= entry.amount
        [ entry.id, balance_after ]
      end
      @projected_balance = @account_balance - @pending_amount
      @movement_filter = params[:filter].presence_in(%w[all charge payment adjust]) || "all"
      @payments = @customer.water_payments.where(status: %w[pending rejected]).includes(:actor, :reviewed_by, receipt_attachment: :blob).order(id: :desc).limit(100).to_a
      @pending_payments = @payments.select { |payment| payment.method == "transfer" && payment.status == "pending" }
      @account_history = (
        @entries.map { |entry| { entry: entry, payment: entry.payment, date: entry.occurred_at, id: entry.id } } +
        @payments.map do |payment|
          { entry: nil, payment: payment, date: payment.received_at, id: payment.id }
        end
      ).sort_by { |item| [ item[:date], item[:id] ] }.reverse
      @visible_history = case @movement_filter
      when "charge" then @account_history.select { |item| item[:entry] && %w[opening sale].include?(item[:entry].kind) }
      when "payment" then @account_history.select { |item| item[:entry].nil? || item[:entry].kind == "payment" }
      when "adjust" then @account_history.select { |item| item[:entry] && %w[adjustment reversal].include?(item[:entry].kind) }
      else @account_history
      end
      @account_filter = if @pending_amount.positive?
        "pending"
      elsif !@customer.water_account_opening_known?
        nil
      elsif @account_balance.positive?
        "debt"
      elsif @account_balance.zero?
        "current"
      end
      @last_payment_at = @customer.water_payments.where(status: "confirmed").maximum(:received_at)
      @recent_stops = current_company.stops.where(customer: @customer).order(scheduled_date: :desc, id: :desc).limit(25)
    end

    def create_payment
      if params[:office_request_id].blank?
        raise Water::RecordPayment::InvalidPayment, "Falta la clave de pago; recargá el formulario."
      end
      customer = current_company.customers.find(params[:customer_id])
      stop = current_company.stops.where(customer: customer).find_by(id: params[:stop_id]) if params[:stop_id].present?
      if params[:stop_id].present? && stop.nil?
        raise Water::RecordPayment::InvalidPayment, "La visita no pertenece al cliente."
      end
      receipt_blob = receipt_blob_for
      Water::RecordPayment.new(customer: customer, stop: stop, actor: current_user,
        amount: params[:amount], method: params[:method], source: "office",
        reference: params[:reference], receipt_blob: receipt_blob, office_request_id: params[:office_request_id],
        received_on: params[:received_on]).call
      redirect_to admin_water_account_path(customer), notice: "Pago registrado."
    rescue Water::RecordPayment::InvalidPayment, ActiveRecord::RecordInvalid => e
      redirect_to admin_water_account_path(params[:customer_id]), alert: e.message
    end

    def direct_upload_receipt
      current_company.customers.find(params[:customer_id])
      blob = DirectUploads::CreateBlob.new(
        company: current_company,
        user: current_user,
        attributes: params.expect(blob: %i[filename content_type byte_size checksum]),
        allowed_content_types: WaterPayment::RECEIPT_CONTENT_TYPES,
        max_file_size: WaterPayment::MAX_RECEIPT_SIZE,
        error_message: "El comprobante debe ser una imagen JPEG, PNG, WebP o un PDF de hasta 10 MB."
      ).call
      render json: blob.as_json(root: false, methods: :signed_id).merge(
        direct_upload: {
          url: blob.service_url_for_direct_upload,
          headers: blob.service_headers_for_direct_upload
        }
      )
    rescue DirectUploads::CreateBlob::InvalidUpload => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    def download_receipt
      customer = current_company.customers.find(params[:customer_id])
      payment = current_company.water_payments.where(customer: customer).find(params[:payment_id])
      raise ActiveRecord::RecordNotFound unless payment.receipt.attached?

      response.headers["Cache-Control"] = "private, no-store"
      response.headers["X-Content-Type-Options"] = "nosniff"
      send_data payment.receipt.download,
        filename: payment.receipt.filename.to_s,
        type: payment.receipt.content_type,
        disposition: "attachment"
    end

    def review_transfer
      payment = current_company.water_payments.find(params[:id])
      Water::ReviewTransfer.new(payment: payment, reviewer: current_user,
        decision: params[:decision], reason: params[:reason]).call
      redirect_to admin_water_account_path(payment.customer), notice: "Transferencia revisada."
    rescue Water::ReviewTransfer::InvalidReview, ActiveRecord::RecordInvalid => e
      redirect_to admin_water_account_path(payment.customer), alert: e.message
    end

    def confirm_opening
      customer = current_company.customers.find(params[:customer_id])
      Water::ConfirmAccountOpening.new(customer: customer, actor: current_user,
        amount: params[:amount], direction: params[:direction],
        office_request_id: params[:office_request_id]).call
      redirect_to admin_water_account_path(customer), notice: "Saldo de cuenta confirmado."
    rescue Water::ConfirmAccountOpening::InvalidOpening, Water::AdjustAccount::InvalidAdjustment => e
      redirect_to admin_water_account_path(params[:customer_id]), alert: e.message
    end

    def export_customers
      customers = current_company.customers.includes(:locality).order(:name, :id).to_a
      ids = customers.map(&:id)
      balances = current_company.water_account_entries.where(customer_id: ids).group(:customer_id).sum(:amount)
      pending = current_company.water_payments.where(customer_id: ids, method: "transfer", status: "pending").group(:customer_id).sum(:amount)
      csv = CSV.generate(col_sep: ";", encoding: "UTF-8") do |out|
        out << [ "Código cliente", "Cliente", "Domicilio", "Localidad", "Envases 20 L", "Envases 12 L", "Apertura conocida", "Saldo confirmado ARS", "Transferencias a revisar ARS", "Saldo proyectado ARS" ]
        customers.each do |customer|
          balance = balances.fetch(customer.id, 0).to_d
          pending_amount = pending.fetch(customer.id, 0).to_d
          out << [ customer.external_code, customer.display_name, customer.full_street, customer.locality.name,
            (customer.water_balance_20l if customer.water_balance_20l_known?),
            (customer.water_balance_12l if customer.water_balance_12l_known?),
            customer.water_account_opening_known? ? "Sí" : "No",
            (decimal_csv(balance) if customer.water_account_opening_known?),
            decimal_csv(pending_amount),
            (decimal_csv(balance - pending_amount) if customer.water_account_opening_known?) ].map { |value| safe_csv(value) }
        end
      end
      send_data "\uFEFF#{csv}", filename: "cartera_agua_#{Date.current}.csv", type: "text/csv; charset=utf-8"
    end

    def export_visits
      from = Date.iso8601(params[:from].presence || Date.current.iso8601)
      to = Date.iso8601(params[:to].presence || from.iso8601)
      raise ArgumentError, "Elegí un período de hasta 93 días." if to < from || (to - from).to_i > 92

      stops = current_company.stops.where(scheduled_date: from..to)
      if params[:delivery_route_id].present?
        route = current_company.delivery_routes.find(params[:delivery_route_id])
        stops = stops.where(delivery_route_id: route.id)
      end
      stops = stops.includes(:customer, :water_payments, delivery_route: :driver).order(:scheduled_date, :id)
      csv = CSV.generate(col_sep: ";", encoding: "UTF-8") do |out|
        out << [ "Fecha visita", "ID visita", "Código cliente", "Cliente", "Ruta", "Repartidor", "Resultado",
          "Previstos 20 L", "Previstos 12 L", "Entregados 20 L", "Entregados 12 L",
          "Vacíos retirados 20 L", "Vacíos retirados 12 L", "Pendientes confirmados 20 L", "Pendientes confirmados 12 L",
          "Venta real ARS", "Efectivo repartidor ARS", "Transferencia confirmada repartidor ARS",
          "Transferencia a revisar repartidor ARS", "Pagos oficina vinculados ARS" ]
        stops.each do |stop|
          payments = stop.water_payments.to_a
          amount = ->(method, status, source) { decimal_csv(payments.select { |p| p.method == method && p.status == status && p.source == source }.sum(&:amount).to_d) }
          office = decimal_csv(payments.select { |p| p.source == "office" && p.status == "confirmed" }.sum(&:amount).to_d)
          out << [ stop.scheduled_date.iso8601, stop.id, stop.customer.external_code, stop.customer.display_name,
            stop.delivery_route&.display_name, stop.delivery_route&.driver&.name,
            Stop::STATUS_LABELS.fetch(stop.status), stop.water_planned_20l, stop.water_planned_12l,
            stop.water_delivered_20l, stop.water_delivered_12l, stop.water_returned_20l, stop.water_returned_12l,
            stop.water_pending_20l, stop.water_pending_12l, decimal_csv(stop.water_delivered_value),
            amount.call("cash", "confirmed", "driver"), amount.call("transfer", "confirmed", "driver"),
            amount.call("transfer", "pending", "driver"), office ].map { |value| safe_csv(value) }
        end
      end
      send_data "\uFEFF#{csv}", filename: "visitas_agua_#{from}_#{to}.csv", type: "text/csv; charset=utf-8"
    rescue ArgumentError, ActiveRecord::RecordNotFound => e
      redirect_to admin_water_accounts_path, alert: e.message
    end

    def export_movements
      from = Date.iso8601(params[:from].presence || (Date.current - 30.days).iso8601)
      to = Date.iso8601(params[:to].presence || Date.current.iso8601)
      raise ArgumentError, "Elegí un período de hasta 93 días." if to < from || (to - from).to_i > 92

      operation_time = "CASE WHEN water_account_entries.kind = 'sale' THEN COALESCE(stops.completed_at, water_account_entries.created_at) ELSE COALESCE(water_payments.received_at, water_account_entries.created_at) END"
      entries = current_company.water_account_entries
        .left_joins(:payment, :stop)
        .where("#{operation_time} BETWEEN ? AND ?", from.beginning_of_day, to.end_of_day)
        .includes(:customer, :stop, :payment, :actor)
        .order(Arel.sql("#{operation_time}, water_account_entries.id"))
      csv = CSV.generate(col_sep: ";", encoding: "UTF-8") do |out|
        out << [ "Fecha operación", "Fecha sincronización o carga", "Fecha confirmación", "Fecha asiento", "Código cliente", "Cliente", "Tipo", "Visita", "Medio pago", "Origen pago", "Estado pago", "Referencia", "Motivo", "Actor", "Debe ARS", "Haber ARS" ]
        entries.each do |entry|
          amount = entry.amount.to_d
          out << [ entry.occurred_at.iso8601, (entry.payment&.created_at || entry.created_at).iso8601,
            entry.payment&.reviewed_at&.iso8601, entry.created_at.iso8601,
            entry.customer.external_code, entry.customer.display_name,
            entry.kind, entry.stop_id, entry.payment&.method, entry.payment&.source,
            entry.payment&.status, entry.payment&.reference, entry.reason, entry.actor&.name,
            (amount.positive? ? decimal_csv(amount) : "0.00"), (amount.negative? ? decimal_csv(-amount) : "0.00") ].map { |value| safe_csv(value) }
        end
      end
      send_data "\uFEFF#{csv}", filename: "movimientos_agua_#{from}_#{to}.csv", type: "text/csv; charset=utf-8"
    rescue ArgumentError => e
      redirect_to admin_water_accounts_path, alert: e.message
    end

    private

    def receipt_blob_for
      signed_id = params[:receipt_signed_blob_id].to_s.strip
      return if signed_id.blank?

      ActiveStorage::Blob.find_signed(signed_id) ||
        raise(Water::RecordPayment::InvalidPayment, "El comprobante no es válido o no pertenece a esta empresa.")
    end

    def decimal_csv(value)
      text = value.to_d.to_s("F")
      whole, fraction = text.split(".", 2)
      "#{whole}.#{fraction.to_s.ljust(2, '0')}"
    end

    def safe_csv(value)
      text = value.to_s
      return text if text.match?(/\A-?\d+(?:\.\d+)?\z/)
      text.match?(/\A[=+\-@]/) ? "'#{text}" : text
    end
  end
end
