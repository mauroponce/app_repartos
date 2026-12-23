module Imports
  # Revisa dependencias y aperturas sin escribir ni autorizar la importación.
  class ReviewWaterWorkbookV2Details
    MAX_INTEGER = 2_147_483_647
    MAX_AMOUNT = BigDecimal("9999999999.99")

    def initialize(company:, parsed:, clients:, products:, containers:, errors:, reference_date:)
      @company, @parsed, @errors, @reference_date = company, parsed, errors, reference_date
      @clients = clients.index_by { |row| row[:proposed][:external_code] }
      @products = products.index_by { |row| row[:proposed][:external_code] }
      @containers = containers.index_by { |row| row[:proposed][:external_code] }
    end

    def call
      @customers = @company.customers.includes(:customer_products, :customer_container_balances,
        :water_container_movements, :water_account_entries, :customer_schedules).index_by(&:id)
      @opening_evidence = WaterWorkbookV2Opening.where(company_id: @company.id).index_by { |entry| [ entry.customer_id, entry.kind, entry.returnable_container_type_id ] }
      @drivers = @company.users.where(role: "driver").to_a
      @drivers_by_name = @drivers.select(&:active?).group_by { |driver| Locality.normalize_text(driver.name) }
      @drivers_by_id = @drivers.index_by(&:id)
      @schedules = CustomerSchedule.where(company_id: @company.id).includes(:customer).to_a
      consumptions = @parsed.usual_consumptions.map { |row| review_consumption(row) }
      monetary = @parsed.clients.map { |row| review_monetary_opening(row) }
      containers = @parsed.opening_containers.map { |row| review_container_opening(row) }
      routes = @parsed.routes.map { |row| review_route(row) }
      duplicates(consumptions, [ :customer_code, :product_code ], "Código producto")
      duplicates(containers, [ :customer_code, :container_code ], "Código tipo de envase")
      duplicates(routes, [ :customer_code, :weekday ], "Día de entrega")
      check_orders(routes)
      { consumptions: consumptions, monetary_openings: monetary, container_openings: containers, routes: routes }
    end

    private

    def review_consumption(row)
      data = row[:data]
      customer_row = @clients[data["Código cliente"]]
      product_row = @products[data["Código producto"]]
      customer = @customers[customer_row&.dig(:record_id)]
      product_id = product_row&.dig(:record_id)
      record = customer&.customer_products&.find { |entry| entry.product_id == product_id } if product_id
      existing = { usual_quantity: record&.usual_quantity, special_price: record&.special_price }
      proposed = { usual_quantity: data["Cantidad habitual"], special_price: data["Precio especial en ARS"] }
      refs = { customer_code: data["Código cliente"], customer_id: customer_row&.dig(:record_id),
        product_code: data["Código producto"], product_id: product_id }
      refs[:updated_at] = record&.updated_at
      item = build("CONSUMOS_HABITUALES", row, record&.id, existing, proposed, refs)
      dependency(item, customer_row, "Código cliente", refs[:customer_code])
      dependency(item, product_row, "Código producto", refs[:product_code])
      quantity = item[:effective][:usual_quantity]
      price = item[:effective][:special_price]
      validate_integer(item, "Cantidad habitual", proposed[:usual_quantity], 0)
      validate_amount(item, "Precio especial en ARS", proposed[:special_price])
      if record.nil? && quantity.nil? && price.nil?
        fail_item(item, "Cantidad habitual", nil, "Indicá una cantidad habitual o un precio especial.")
      end
      historical = product_row&.dig(:effective, :historical_key)
      if customer && historical.present?
        legacy = customer.public_send("water_usual_#{historical.delete_prefix('water_')}")
        if record && (record.usual_quantity || 0) != legacy
          fail_item(item, "Cantidad habitual", quantity, "La cantidad histórica no coincide con el cliente; revisala manualmente.")
        end
        item[:effective][:usual_quantity] = legacy if record.nil? && proposed[:usual_quantity].nil? && legacy.positive?
        item[:references][:legacy_quantity] = legacy
      end
      finish(item)
      if product_row && product_row.dig(:effective, :active) == false && item[:action] != :unchanged
        fail_item(item, "Código producto", refs[:product_code], "El producto debe estar activo para registrar o modificar el consumo.")
      end
      finish(item)
    end

    def review_monetary_opening(row)
      data = row[:data]
      customer_row = @clients[data["Código cliente"]]
      customer = @customers[customer_row&.dig(:record_id)]
      debt, credit = data.values_at("Deuda inicial", "Saldo a favor inicial")
      specified = !debt.nil? || !credit.nil?
      amount = debt.to_d - credit.to_d if specified
      existing = account_opening(customer)
      proposed = { amount: amount, known: (true if specified) }
      refs = { customer_code: data["Código cliente"], customer_id: customer&.id,
        entries: customer&.water_account_entries&.map { |entry| [ entry.id, entry.updated_at ] }&.sort_by(&:first) }
      item = build("CLIENTES", row, existing[:entry_id], existing, proposed, refs)
      dependency(item, customer_row, "Código cliente", refs[:customer_code])
      validate_amount(item, "Deuda inicial", debt)
      validate_amount(item, "Saldo a favor inicial", credit)
      if debt.to_d.positive? && credit.to_d.positive?
        fail_item(item, "Saldo a favor inicial", credit, "No puede haber deuda y saldo a favor positivos a la vez.")
      end
      if customer && specified && (!existing[:known] || !existing[:verifiable] || existing[:amount] != amount)
        fail_item(item, "Deuda inicial", amount, "La apertura es desconocida, incompatible o no verificable; revisala manualmente.")
      end
      item[:effective] = if specified
        existing.merge(amount: amount, known: true)
      else
        existing
      end
      finish_opening(item, specified, customer.present?)
    end

    def account_opening(customer)
      return { known: false, amount: nil, verifiable: false, entry_id: nil } unless customer
      evidence = @opening_evidence[[ customer.id, "account", nil ]]
      if evidence && customer.water_account_opening_known?
        return { known: true, amount: evidence.amount, verifiable: true, entry_id: nil }
      end
      entries = customer.water_account_entries.sort_by(&:id)
      openings = entries.select { |entry| entry.kind == "opening" }
      known = customer.water_account_opening_known?
      valid_entry = openings.one? && entries.first.id == openings.first.id
      known_zero = openings.empty? && entries.empty? && known
      { known: known, amount: (openings.first.amount if valid_entry) || (0.to_d if known_zero),
        verifiable: known && (valid_entry || known_zero), entry_id: openings.first&.id }
    end

    def review_container_opening(row)
      data = row[:data]
      customer_row = @clients[data["Código cliente"]]
      type_row = @containers[data["Código tipo de envase"]]
      customer = @customers[customer_row&.dig(:record_id)]
      type_id = type_row&.dig(:record_id)
      existing = container_opening(customer, type_id, type_row&.dig(:effective, :historical_key))
      quantity = data["Cantidad inicial"]
      refs = { customer_code: data["Código cliente"], customer_id: customer&.id,
        container_code: data["Código tipo de envase"], container_type_id: type_id,
        movements: customer&.water_container_movements&.select { |entry| entry.returnable_container_type_id == type_id }&.map { |entry| [ entry.id, entry.updated_at ] }&.sort_by(&:first) }
      item = build("ENVASES_INICIALES", row, existing[:balance_id], existing, { quantity: quantity, known: (true unless quantity.nil?) }, refs)
      dependency(item, customer_row, "Código cliente", refs[:customer_code])
      dependency(item, type_row, "Código tipo de envase", refs[:container_code])
      validate_integer(item, "Cantidad inicial", quantity, 0)
      if customer && !quantity.nil? && (!existing[:known] || !existing[:verifiable] || existing[:quantity] != quantity)
        fail_item(item, "Cantidad inicial", quantity, "La apertura es desconocida, incompatible o no verificable; revisala manualmente.")
      end
      item[:effective] = quantity.nil? ? existing : existing.merge(quantity: quantity, known: true)
      finish_opening(item, !quantity.nil?, customer.present?)
    end

    def container_opening(customer, type_id, historical)
      unknown = { known: false, quantity: nil, verifiable: false, balance_id: nil, movement_id: nil }
      return unknown unless customer && type_id
      balance = customer.customer_container_balances.find { |entry| entry.returnable_container_type_id == type_id }
      movements = customer.water_container_movements.select { |entry| entry.returnable_container_type_id == type_id }.sort_by(&:id)
      initials = movements.select { |entry| entry.kind == "initial" }
      valid_initial = initials.one? && movements.first.id == initials.first.id && initials.first.balance_before == 0
      if historical.present? && balance
        suffix = historical.delete_prefix("water_")
        return unknown.merge(balance_id: balance.id) unless [ balance.quantity, balance.opening_known ] ==
          [ customer.public_send("water_balance_#{suffix}"), customer.public_send("water_balance_#{suffix}_known") ]
      end
      known = balance&.opening_known? || false
      evidence = @opening_evidence[[ customer.id, "container", type_id ]]
      if known && evidence
        return { known: true, quantity: evidence.quantity, verifiable: true, balance_id: balance.id, movement_id: initials.first&.id }
      end
      no_activity = movements.empty? && known
      quantity = valid_initial ? initials.first.balance_after : (balance.quantity if no_activity)
      { known: known, quantity: quantity, verifiable: known && (valid_initial || no_activity),
        balance_id: balance&.id, movement_id: initials.first&.id }
    end

    def review_route(row)
      data = row[:data]
      customer_row = @clients[data["Código cliente"]]
      customer = @customers[customer_row&.dig(:record_id)]
      weekday = ParseWaterWorkbookV2::WEEKDAYS[Locality.normalize_text(data["Día de entrega"])]
      matches = @schedules.select { |schedule| schedule.customer_id == customer&.id && schedule.weekday == weekday }
      schedule = matches.one? ? matches.first : nil
      existing = { weekday: schedule&.weekday, usual_driver_id: schedule && (schedule.usual_driver_id || customer.usual_driver_id),
        interval_weeks: schedule&.interval_weeks, starts_on: schedule&.starts_on, ends_on: schedule&.ends_on,
        usual_order: schedule&.usual_order, time_window_mode: schedule&.time_window_mode,
        preferred_time: clock_value(schedule&.preferred_time), window_start: clock_value(schedule&.window_start),
        window_end: clock_value(schedule&.window_end) }
      raw_driver = data["Repartidor"]
      drivers = raw_driver.nil? ? [] : @drivers_by_name.fetch(Locality.normalize_text(raw_driver), [])
      frequency = { "semanal" => 1, "quincenal" => 2 }[Locality.normalize_text(data["Frecuencia"])]
      anchor = data["Fecha de próxima visita"]
      proposed = { weekday: weekday, usual_driver_id: drivers.one? ? drivers.first.id : nil,
        interval_weeks: frequency, starts_on: anchor, usual_order: data["Orden habitual"] }
      refs = { customer_code: data["Código cliente"], customer_id: customer&.id, weekday: weekday }
      item = build("RECORRIDOS", row, schedule&.id, existing, proposed, refs)
      dependency(item, customer_row, "Código cliente", refs[:customer_code])
      fail_item(item, "Día de entrega", weekday, "Hay varios recorridos para este cliente y día.") if matches.many?
      if schedule && (!schedule.active? || (schedule.ends_on && (schedule.ends_on < [ @reference_date, Date.current ].max || (anchor && anchor > schedule.ends_on))))
        fail_item(item, "Día de entrega", weekday, "El recorrido existente está inactivo o finalizado; revisalo manualmente.")
      end
      if raw_driver && !drivers.one?
        fail_item(item, "Repartidor", raw_driver, "Indicá un repartidor activo de la empresa con nombre inequívoco.")
      end
      driver_id = item[:effective][:usual_driver_id]
      unless driver_id && @drivers_by_id[driver_id]&.active?
        fail_item(item, "Repartidor", raw_driver, "El recorrido necesita un repartidor activo de la empresa.")
      end
      interval = item[:effective][:interval_weeks]
      fail_item(item, "Frecuencia", data["Frecuencia"], "Indicá una frecuencia semanal o quincenal.") unless [ 1, 2 ].include?(interval)
      item[:effective][:starts_on] = @reference_date if schedule.nil? && interval == 1 && anchor.nil?
      if interval == 2 && !anchor && (!schedule || schedule.interval_weeks != 2 || schedule.starts_on.nil?)
        fail_item(item, "Fecha de próxima visita", anchor, "La frecuencia quincenal necesita una fecha explícita para determinar su fase.")
      end
      if anchor && weekday && anchor.cwday != weekday
        fail_item(item, "Fecha de próxima visita", anchor, "La fecha no coincide con el día de entrega.")
      end
      if schedule && anchor && interval == schedule.interval_weeks &&
          (interval == 1 || RecurrenceOverlap.possible?(interval_a: 2, start_a: schedule.starts_on, interval_b: 2, start_b: anchor))
        item[:effective][:starts_on] = schedule.starts_on
      end
      raw_window = data["Franja horaria"]
      if raw_window
        window = AddressNormalizer.new(company: @company).parse_time_window(raw_window)
        if window
          item[:proposed].merge!({ time_window_mode: nil, preferred_time: nil, window_start: nil, window_end: nil }.merge(window))
          item[:effective].merge!(item[:proposed].slice(:time_window_mode, :preferred_time, :window_start, :window_end))
        else
          fail_item(item, "Franja horaria", raw_window, "Indicá una franja horaria válida.")
        end
      end
      validate_integer(item, "Orden habitual", proposed[:usual_order], 1)
      item[:references][:driver_id] = driver_id
      item[:references][:driver_updated_at] = @drivers_by_id[driver_id]&.updated_at
      item[:references][:updated_at] = schedule&.updated_at
      finish(item)
    end

    def clock_value(value)
      value&.strftime("%H:%M")
    end

    def build(sheet, row, id, existing, proposed, references)
      { sheet: sheet, row_number: row[:row_number], record_id: id, existing: existing, proposed: proposed,
        effective: existing.merge(proposed.reject { |_, value| value.nil? }), references: references,
        errors: [], warnings: [], action: nil }
    end

    def dependency(item, parent, column, value)
      fail_item(item, column, value, "La referencia no existe o tiene conflictos en la revisión.") if parent.nil? || parent[:action] == :conflict
    end

    def fail_item(item, column, value, message)
      error = { sheet: item[:sheet], row: item[:row_number], column: column, value: value, message: message }
      item[:errors] << error
      @errors << error
      item[:action] = :conflict
    end

    def validate_integer(item, column, value, minimum)
      return if value.nil? || (value.is_a?(Integer) && value.between?(minimum, MAX_INTEGER))
      fail_item(item, column, value, "Indicá un entero entre #{minimum} y #{MAX_INTEGER}.")
    end

    def validate_amount(item, column, value)
      return if value.nil? || (value.is_a?(Numeric) && value.finite? && value >= 0 && value <= MAX_AMOUNT && value.to_d.round(2) == value.to_d)
      fail_item(item, column, value, "Indicá un importe válido, no negativo y con hasta dos decimales.")
    end

    def finish(item)
      item[:action] = if item[:errors].any?
        :conflict
      elsif item[:record_id].nil?
        :create
      elsif item[:existing] != item[:effective]
        :update
      else
        :unchanged
      end
      item
    end

    def finish_opening(item, specified, customer_exists)
      item[:action] = if item[:errors].any?
        :conflict
      elsif !specified || customer_exists
        :unchanged
      else
        :create
      end
      item
    end

    def duplicates(items, fields, column)
      items.group_by { |item| item[:references].values_at(*fields) }.each do |key, group|
        next if key.any?(&:nil?) || group.one?
        group.each { |item| fail_item(item, column, key.last, "Hay filas duplicadas para la misma referencia.") }
      end
    end

    def check_orders(routes)
      imported_ids = routes.reject { |item| item[:action] == :conflict }.filter_map { |item| item[:record_id] }
      candidates = @schedules.filter_map do |schedule|
        next if imported_ids.include?(schedule.id) || !schedule.active?
        { driver: schedule.usual_driver_id || schedule.customer.usual_driver_id, weekday: schedule.weekday,
          order: schedule.usual_order, interval: schedule.interval_weeks, start: schedule.starts_on, end: schedule.ends_on }
      end
      routes.each do |item|
        next if item[:action] == :conflict
        values = item[:effective]
        candidates << { driver: values[:usual_driver_id], weekday: values[:weekday], order: values[:usual_order],
          interval: values[:interval_weeks], start: values[:starts_on], end: values[:ends_on], item: item }
      end
      candidates.combination(2) do |a, b|
        next unless (a[:item] || b[:item]) && a[:driver] && a[:order] &&
          [ a[:driver], a[:weekday], a[:order] ] == [ b[:driver], b[:weekday], b[:order] ]
        next unless RecurrenceOverlap.possible?(interval_a: a[:interval], start_a: a[:start], end_a: a[:end],
          interval_b: b[:interval], start_b: b[:start], end_b: b[:end], weekday: a[:weekday], as_of: @reference_date)
        [ a[:item], b[:item] ].compact.each do |item|
          fail_item(item, "Orden habitual", item[:effective][:usual_order], "El orden coincide con otro recorrido en una fecha posible.")
        end
      end
    end
  end
end
