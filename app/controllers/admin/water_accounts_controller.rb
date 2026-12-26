require "csv"

module Admin
  class WaterAccountsController < BaseController
    include ActiveStorage::SetCurrent

    before_action :require_water_profile!
    before_action :set_listing_context, only: %i[show create_payment create_adjustment review_transfer confirm_opening]

    def index
      @query = params[:q].to_s.strip
      @filter = params[:filter].presence_in(%w[debt all current credit pending transfers]) || "debt"
      @sort = params[:sort].presence_in(%w[debt name balance last_payment]) || "debt"
      @usual_driver_id = params[:usual_driver_id].to_s
      company_id = current_company.id.to_i
      entries = WaterAccountEntry.where(company_id: company_id).select("customer_id, SUM(amount) AS balance").group(:customer_id).to_sql
      payments = WaterPayment.where(company_id: company_id).select("customer_id, MAX(received_at) FILTER (WHERE status = 'confirmed') AS last_payment, SUM(amount) FILTER (WHERE status = 'pending' AND method = 'transfer') AS pending").group(:customer_id).to_sql
      scope = current_company.customers.joins("LEFT JOIN (#{entries}) account_totals ON account_totals.customer_id = customers.id")
        .joins("LEFT JOIN (#{payments}) payment_totals ON payment_totals.customer_id = customers.id")
      balance = "COALESCE(account_totals.balance, 0)"
      pending = "COALESCE(payment_totals.pending, 0)"
      totals = scope.pick(Arel.sql("COALESCE(SUM(CASE WHEN customers.water_account_opening_known AND #{balance} > 0 THEN #{balance} ELSE 0 END), 0)"),
        Arel.sql("COUNT(*) FILTER (WHERE customers.water_account_opening_known AND #{balance} > 0)"),
        Arel.sql("COALESCE(SUM(CASE WHEN customers.water_account_opening_known AND #{balance} < 0 THEN -#{balance} ELSE 0 END), 0)"),
        Arel.sql("COUNT(*) FILTER (WHERE NOT customers.water_account_opening_known)"))
      @total_debt, @debt_count, @total_credit, @unconfirmed_count = totals
      transfers = current_company.water_payments.where(method: "transfer", status: "pending")
      @pending_transfer_count = transfers.count
      @pending_transfer_total = transfers.sum(:amount)
      @collected_this_month = current_company.water_payments.where(status: "confirmed", received_at: Time.current.beginning_of_month..Time.current.end_of_month).sum(:amount)
      if @query.present?
        term = "%#{ActiveRecord::Base.sanitize_sql_like(@query)}%"
        scope = scope.left_joins(:locality).where("customers.name ILIKE :q OR customers.external_code ILIKE :q OR customers.street ILIKE :q OR customers.street_number ILIKE :q OR customers.phone ILIKE :q OR customers.address_details ILIKE :q OR localities.name ILIKE :q OR CONCAT_WS(', ', CONCAT_WS(' ', NULLIF(customers.street, ''), NULLIF(customers.street_number, '')), NULLIF(localities.name, '')) ILIKE :q", q: term)
      end
      scope = scope.where(usual_driver_id: nil) if @usual_driver_id == "none"
      scope = scope.where(usual_driver_id: @usual_driver_id) if @usual_driver_id.match?(/\A\d+\z/)
      scope = case @filter
      when "debt" then scope.where("customers.water_account_opening_known AND #{balance} > 0")
      when "credit" then scope.where("customers.water_account_opening_known AND #{balance} < 0")
      when "current" then scope.where("customers.water_account_opening_known AND #{balance} = 0")
      when "pending" then scope.where("NOT customers.water_account_opening_known")
      when "transfers" then scope.where("#{pending} > 0")
      else scope
      end
      @total = scope.count
      @page = [ [ params[:page].to_i, 1 ].max, [ (@total.to_f / 20).ceil, 1 ].max ].min
      order = case @sort
      when "name" then "LOWER(COALESCE(NULLIF(customers.name, ''), customers.street)) ASC"
      when "balance" then "CASE WHEN customers.water_account_opening_known THEN #{balance} END ASC NULLS LAST"
      when "last_payment" then "payment_totals.last_payment DESC NULLS LAST"
      else "#{balance} DESC"
      end
      @customers = scope.select("customers.*, #{balance} AS account_balance, #{pending} AS pending_amount, payment_totals.last_payment AS last_payment")
        .includes(:locality, :usual_driver, :customer_schedules).order(Arel.sql("#{order}, customers.id ASC")).limit(20).offset((@page - 1) * 20).to_a
      @drivers = current_company.users.where(id: current_company.customers.where.not(usual_driver_id: nil).select(:usual_driver_id)).order(:name)
      ranked_stops = current_company.stops.where(customer_id: @customers.map(&:id))
        .select("stops.*, ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY scheduled_date DESC, id DESC) AS row_number")
      @recent_stops_by_customer = Stop.from("(#{ranked_stops.to_sql}) stops").where("row_number <= 25").order(scheduled_date: :desc, id: :desc).group_by(&:customer_id)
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
      @entries = @customer.water_account_entries.includes(:actor, { stop: [ :stop_product_lines, :sync_operations ] }, payment: [ :actor, :delivery_route, { receipt_attachment: :blob } ]).order(id: :desc).limit(100).to_a
      running = @account_balance
      @running_balances = @entries.to_h do |entry|
        balance_after = running
        running -= entry.amount
        [ entry.id, balance_after ]
      end
      @projected_balance = @account_balance - @pending_amount
      @movement_filter = params[:filter].presence_in(%w[all charge payment adjust]) || "all"
      @payments = @customer.water_payments.where(status: %w[pending rejected]).includes(:actor, :reviewed_by, :delivery_route, receipt_attachment: :blob).order(id: :desc).limit(100).to_a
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
      redirect_to payment_return_path(customer), notice: "Pago registrado."
    rescue Water::RecordPayment::InvalidPayment, ActiveRecord::RecordInvalid => e
      redirect_to payment_return_path(params[:customer_id]), alert: e.message
    end

    def create_adjustment
      customer = current_company.customers.find(params[:customer_id])
      raise Water::AdjustAccount::InvalidAdjustment, "Confirmá el saldo inicial antes de registrar un ajuste." unless customer.water_account_opening_known?

      Water::AdjustAccount.new(customer: customer, actor: current_user, amount: params[:amount],
        direction: params[:direction], reason: params[:reason], office_request_id: params[:office_request_id]).call
      redirect_to payment_return_path(customer), notice: "Ajuste registrado en la cuenta."
    rescue Water::AdjustAccount::InvalidAdjustment, ActiveRecord::RecordInvalid => e
      redirect_to payment_return_path(params[:customer_id]), alert: e.message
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
      redirect_to admin_water_account_path(payment.customer, listing: @listing_context.presence), notice: "Transferencia revisada."
    rescue Water::ReviewTransfer::InvalidReview, ActiveRecord::RecordInvalid => e
      redirect_to admin_water_account_path(payment.customer, listing: @listing_context.presence), alert: e.message
    end

    def confirm_opening
      customer = current_company.customers.find(params[:customer_id])
      Water::ConfirmAccountOpening.new(customer: customer, actor: current_user,
        amount: params[:amount], direction: params[:direction],
        office_request_id: params[:office_request_id]).call
      redirect_to admin_water_account_path(customer, listing: @listing_context.presence), notice: "Saldo de cuenta confirmado."
    rescue Water::ConfirmAccountOpening::InvalidOpening, Water::AdjustAccount::InvalidAdjustment => e
      redirect_to admin_water_account_path(params[:customer_id], listing: @listing_context.presence), alert: e.message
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

    def export_containers
      customers = current_company.customers.order(:name, :id).to_a
      types = current_company.returnable_container_types.order(:name, :id).to_a
      balances = current_company.customer_container_balances.where(customer_id: customers.map(&:id))
        .index_by { |balance| [ balance.customer_id, balance.returnable_container_type_id ] }
      csv = CSV.generate(col_sep: ";", encoding: "UTF-8") do |out|
        out << [ "Código cliente", "Cliente", "Tipo de envase", "Saldo", "Estado" ]
        customers.each do |customer|
          types.each do |type|
            balance = balances[[ customer.id, type.id ]]
            known = balance&.opening_known?
            out << [ customer.external_code, customer.display_name, type.name, (balance.quantity if known),
              known ? "Conocido" : "Desconocido" ].map { |value| safe_csv(value) }
          end
        end
      end
      send_data "\uFEFF#{csv}", filename: "envases_#{Date.current}.csv", type: "text/csv; charset=utf-8"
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
      stops = stops.includes(:customer, :water_payments, :stop_product_lines, delivery_route: :driver).order(:scheduled_date, :id)
      independent = current_company.water_payments.where(stop_id: nil, source: "driver")
        .joins(:delivery_route).where(delivery_routes: { scheduled_date: from..to })
      independent = independent.where(delivery_route_id: route.id) if params[:delivery_route_id].present?
      independent = independent.includes(:customer, :actor, :delivery_route).order(:id)
      csv = CSV.generate(col_sep: ";", encoding: "UTF-8") do |out|
        out << [ "Fecha visita", "ID visita", "Código cliente", "Cliente", "Ruta", "Repartidor", "Resultado",
          "Previstos 20 L", "Previstos 12 L", "Entregados 20 L", "Entregados 12 L",
          "Vacíos retirados 20 L", "Vacíos retirados 12 L", "Pendientes confirmados 20 L", "Pendientes confirmados 12 L",
          "Venta real ARS", "Efectivo repartidor ARS", "Transferencia confirmada repartidor ARS",
          "Transferencia a revisar repartidor ARS", "Pagos oficina vinculados ARS",
          "Productos previstos", "Productos entregados", "Productos pendientes", "Venta completa" ]
        stops.each do |stop|
          payments = stop.water_payments.to_a
          products = Water::OperationalProductSummary.new([ stop ])
          product_text = ->(items) { items.map { |item| "#{item[:quantity]} #{item[:name]} (#{Product::SALE_UNIT_LABELS.fetch(item[:unit], item[:unit])})" }.join(" · ") }
          sale = products.delivered_value
          amount = ->(method, status, source) { decimal_csv(payments.select { |p| p.method == method && p.status == status && p.source == source }.sum(&:amount).to_d) }
          office = decimal_csv(payments.select { |p| p.source == "office" && p.status == "confirmed" }.sum(&:amount).to_d)
          out << [ stop.scheduled_date.iso8601, stop.id, stop.customer.external_code, stop.customer.display_name,
            stop.delivery_route&.display_name, stop.delivery_route&.driver&.name,
            Stop::STATUS_LABELS.fetch(stop.status), stop.water_planned_20l, stop.water_planned_12l,
            stop.water_delivered_20l, stop.water_delivered_12l, stop.water_returned_20l, stop.water_returned_12l,
            stop.water_pending_20l, stop.water_pending_12l, (decimal_csv(sale) unless sale.nil?),
            amount.call("cash", "confirmed", "driver"), amount.call("transfer", "confirmed", "driver"),
            amount.call("transfer", "pending", "driver"), office, product_text.call(products.planned),
            product_text.call(products.delivered), product_text.call(products.pending), sale.nil? ? "No" : "Sí" ].map { |value| safe_csv(value) }
        end
        independent.each do |payment|
          out << [ payment.delivery_route.scheduled_date.iso8601, nil, payment.customer.external_code,
            payment.customer.display_name, payment.delivery_route.display_name, payment.actor&.name,
            "Cobro independiente", *Array.new(9),
            payment.method == "cash" ? decimal_csv(payment.amount) : nil,
            payment.method == "transfer" && payment.status == "confirmed" ? decimal_csv(payment.amount) : nil,
            payment.method == "transfer" && payment.status == "pending" ? decimal_csv(payment.amount) : nil,
            nil, payment.reference, nil, nil, nil ].map { |value| safe_csv(value) }
        end
      end
      send_data "\uFEFF#{csv}", filename: "visitas_agua_#{from}_#{to}.csv", type: "text/csv; charset=utf-8"
    rescue ArgumentError, ActiveRecord::RecordNotFound => e
      redirect_to admin_water_accounts_path, alert: e.message
    end

    def export_products
      from = Date.iso8601(params[:from].presence || Date.current.iso8601)
      to = Date.iso8601(params[:to].presence || from.iso8601)
      raise ArgumentError, "Elegí un período de hasta 93 días." if to < from || (to - from).to_i > 92

      stops = current_company.stops.where(scheduled_date: from..to, status: Water::ProductSales::CLOSED_STATUSES)
      if params[:delivery_route_id].present?
        route = current_company.delivery_routes.find(params[:delivery_route_id])
        stops = stops.where(delivery_route_id: route.id)
      end
      if params[:driver_id].present?
        driver = current_company.drivers.find(params[:driver_id])
        stops = stops.joins(:delivery_route).where(delivery_routes: { driver_id: driver.id })
      end
      if params[:report_scope] == "1"
        routes = current_company.delivery_routes.active.where("scheduled_date < :today OR status = 'completed'", today: Date.current)
        stops = stops.where(delivery_route_id: routes.select(:id))
      end
      lines = current_company.stop_product_lines.where(stop_id: stops.select(:id), operational: true)
        .where("delivered_quantity > 0").includes(stop: [ :customer, { delivery_route: :driver } ])
      csv = CSV.generate(col_sep: ";", encoding: "UTF-8") do |out|
        out << [ "Fecha visita", "ID visita", "Código cliente", "Cliente", "Repartidor", "Estado", "Producto", "Unidad", "Cantidad entregada", "Precio histórico ARS", "Subtotal ARS" ]
        lines.find_each do |line|
          stop = line.stop
          out << [ stop.scheduled_date.iso8601, stop.id, stop.customer.external_code, stop.customer.display_name,
            stop.delivery_route&.driver&.name, Stop::STATUS_LABELS.fetch(stop.status), line.product_name, line.sale_unit,
            line.delivered_quantity, (decimal_csv(line.unit_price) if line.unit_price),
            (decimal_csv(line.subtotal) if line.unit_price) ].map { |value| safe_csv(value) }
        end
      end
      send_data "\uFEFF#{csv}", filename: "productos_agua_#{from}_#{to}.csv", type: "text/csv; charset=utf-8"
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

    def set_listing_context
      raw = params[:listing].is_a?(ActionController::Parameters) ? params[:listing] : ActionController::Parameters.new
      @listing_context = permitted_listing_context(raw)
    end

    def permitted_listing_context(raw)
      values = raw.permit(:filter, :q, :usual_driver_id, :sort, :page).to_h
      values.delete("filter") unless values["filter"].in?(%w[debt all current credit pending transfers])
      values.delete("sort") unless values["sort"].in?(%w[debt name balance last_payment])
      values.delete("usual_driver_id") unless values["usual_driver_id"].to_s.match?(/\A(?:none|\d+)\z/)
      values.delete("page") unless values["page"].to_s.match?(/\A[1-9]\d*\z/)
      values
    end

    def payment_return_path(customer)
      return admin_water_account_path(customer, listing: @listing_context.presence) unless params[:return_to_listing] == "1"

      admin_water_accounts_path(permitted_listing_context(params))
    end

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
      text.match?(/\A[\s\uFEFF]*[=+\-@]/) ? "'#{text}" : text
    end
  end
end
