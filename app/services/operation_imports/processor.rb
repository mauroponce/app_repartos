require "set"

module OperationImports
  class Processor
    ReviewRequired = Class.new(StandardError)

    def self.product_issues(company, keys)
      issues = []
      keys.to_a.each_slice(250) do |slice|
        company.products.where(name_key: slice).pluck(:name_key, :active, :unit).group_by(&:first).each do |name, matches|
          if matches.size > 1
            issues << "Producto ambiguo: #{name}"
          elsif !matches.first[1]
            issues << "Producto inactivo: #{name}"
          elsif matches.first[2] != "unit"
            issues << "Producto con otra unidad: #{name}"
          end
        end
      end
      issues
    end

    def initialize(import)
      @import = import
      @company = import.company
    end

    def read
      @import.source_file.open do |file|
        reader = Reader.new(file.path, @import.source_file.filename)
        buffer = []
        reader.each_row do |raw, number|
          data, issues = Normalizer.call(raw)
          now = Time.current
          buffer << { company_id: @company.id, operation_import_id: @import.id, number: number, original: raw, data: data, issues: issues, created_at: now, updated_at: now }
          if buffer.size >= 200
            OperationImportRow.insert_all(buffer, unique_by: :operation_rows_source_number)
            buffer.clear
            @import.touch
          end
        end
        OperationImportRow.insert_all(buffer, unique_by: :operation_rows_source_number) if buffer.any?
      end
      @import.update!(total_rows: @import.rows.count, state: "analyzing")
    end

    def analyze_batch
      keys = @import.rows.where(operation_import_group_id: nil).distinct.limit(100).pluck(Arel.sql("data->>'group_key'"))
      @existing_cache = {}
      @company.delivery_orders.where(import_key: keys).includes(:customer, :driver_profile, delivery_order_items: :product).each { |record| @existing_cache[record.import_key] = record }
      @company.delivery_schedules.where(import_key: keys).includes(:customer, :driver_profile, delivery_schedule_items: :product).each { |record| @existing_cache[record.import_key] = record }
      @customer_cache, @driver_cache, @product_issue_cache = {}, {}, {}
      keys.each do |key|
        @import.with_lock do
          rows = @import.rows.where(operation_import_group_id: nil).where("data->>'group_key' = ?", key)
          first = rows.order(:id).first&.data
          next unless first
          issues = []
          fields = %w[cliente calle localidad codigo_cliente repartidor tipo_pedido fecha_puntual dia_semana hora_desde hora_hasta orden_visita]
          seen_products = Set.new
          unresolved_products = Set.new
          repeated_product = false
          row_count = 0
          rows.find_each(batch_size: 500) do |row|
            row_count += 1
            issues.concat(row.issues)
            issues << "Las filas del grupo tienen datos incompatibles" if fields.any? { |field| row.data[field] != first[field] }
            name = Normalizer.key(row.data["nombre_producto"])
            repeated_product = true if name.present? && seen_products.include?(name)
            seen_products.add(name) if name.present?
            unresolved_products.add(name) if name.present? && row.data["product_id"].blank? && !row.data["new_product"]
          end
          issues.uniq!
          if first["referencia_pedido"].blank? && repeated_product
            issues << "Posibles pedidos independientes con la misma combinación; indicá referencia_pedido"
          end
          if first["tipo_pedido"] != "visita_semanal" && seen_products.empty?
            issues << "El pedido no tiene productos"
          end
          unresolved_products.each { |name| @product_issue_cache[name] ||= self.class.product_issues(@company, [ name ]) }
          issues.concat(unresolved_products.flat_map { |name| @product_issue_cache[name] })
          customer, customer_issue = find_customer(first)
          driver, driver_issue = find_driver(first)
          issues << customer_issue if customer_issue
          issues << driver_issue if driver_issue
          if first["codigo_cliente"].present? && @import.rows.where("data->>'customer_key' = ? AND data->>'address_identity_key' <> ?",
              first["customer_key"], first["address_identity_key"]).exists?
            issues << "El mismo código identifica clientes o direcciones diferentes en la planilla"
          end
          group = @import.groups.create!(company: @company, group_key: key, data: first, issues: issues, state: "pending",
            customer: customer, driver_profile: driver, row_count: row_count)
          rows.update_all(operation_import_group_id: group.id)
          group.update!(content_digest: Content.digest(Content.source(group)))
          existing = existing_record(group)
          if existing && issues.empty?
            if existing == :ambiguous
              group.update!(state: "conflict", issues: [ "Hay varios registros anteriores para este cliente, fecha y referencia; elegí cuál corresponde." ])
            elsif Content.digest(Content.source(group)) == Content.digest(Content.saved(existing))
              group.update!(state: "duplicate")
            else
              group.update!(state: "conflict", issues: [ "El registro existente tiene datos diferentes; revisá cliente, repartidor, horario y productos. No se modificó." ])
            end
          else
            group.update!(state: issues.any? ? "review" : "ready")
          end
        end
      end
      remaining = @import.rows.where(operation_import_group_id: nil).exists?
      @import.update!(processed_rows: @import.rows.where.not(operation_import_group_id: nil).count, state: remaining ? "analyzing" : "review")
      remaining
    ensure
      @existing_cache = @customer_cache = @driver_cache = @product_issue_cache = nil
    end

    def commit_batch
      ids = @import.groups.where(state: "ready").order(:id).limit(50).pluck(:id)
      customers_to_geocode = Set.new
      ids.each do |id|
        begin
          customer_id = nil
          @import.with_lock do
            next unless @import.state == "importing"
            @company.with_lock do
              group = @import.groups.lock.find(id)
              next unless group.state == "ready"
              customer_id = commit_group(group)
            end
          end
          customers_to_geocode.add(customer_id) if customer_id
          @import.touch
        rescue ActiveRecord::Deadlocked, ActiveRecord::SerializationFailure, ActiveRecord::ConnectionNotEstablished,
          ActiveRecord::ConnectionTimeoutError
          raise
        rescue ReviewRequired, ActiveRecord::RecordInvalid, ActiveRecord::StatementInvalid => error
          @import.groups.where(id: id).update_all(state: "review", issues: [ "No se pudo guardar el grupo: #{error.message.to_s.first(250)}" ])
        end
      end
      customers_to_geocode.each { |customer_id| GeocodeCustomerJob.perform_later(@company.id, customer_id) }
      remaining = @import.groups.where(state: "ready").exists?
      @import.update!(imported_groups: @import.groups.where(state: "imported").count, state: remaining ? "importing" : "finished")
      remaining
    end

    # Reconcile an edited group without discarding selected customers, drivers
    # or products. Only pending groups may pass through this path.
    def refresh_group!(group)
      rows = group.rows.order(:id).to_a
      return group.destroy! if rows.empty?
      first = rows.first.data
      fields = %w[cliente calle localidad codigo_cliente repartidor tipo_pedido fecha_puntual dia_semana hora_desde hora_hasta orden_visita referencia_pedido]
      issues = rows.flat_map(&:issues)
      issues << "Las filas del grupo tienen datos incompatibles" if rows.any? { |row| fields.any? { |field| row.data[field] != first[field] } }
      products = rows.filter_map { |row| Normalizer.key(row.data["nombre_producto"]) if row.data["nombre_producto"].present? }
      issues << "Posibles pedidos independientes con la misma combinación; indicá referencia_pedido" if first["referencia_pedido"].blank? && products.uniq.size != products.size
      issues << "El pedido no tiene productos" if first["tipo_pedido"] != "visita_semanal" && products.empty?
      issues.concat(self.class.product_issues(@company, rows.filter_map { |row| Normalizer.key(row.data["nombre_producto"]) if row.data["nombre_producto"].present? && row.data["product_id"].blank? && !row.data["new_product"] }.to_set))
      customer, customer_issue = find_customer(first)
      driver, driver_issue = find_driver(first)
      issues << customer_issue if customer_issue && group.decisions["customer_id"].blank? && !group.decisions["new_customer"]
      issues << driver_issue if driver_issue && group.decisions["driver_profile_id"].blank? && !group.decisions["new_driver"]
      group.update!(group_key: first["group_key"], data: first, row_count: rows.size,
        customer: group.decisions["customer_id"].present? ? @company.customers.find(group.decisions["customer_id"]) : customer,
        driver_profile: group.decisions["driver_profile_id"].present? ? @company.driver_profiles.find(group.decisions["driver_profile_id"]) : driver,
        issues: issues.uniq, state: issues.any? ? "review" : "ready")
      group.update!(content_digest: Content.digest(Content.source(group)))
      if issues.empty? && (existing = existing_record(group))
        identical = existing != :ambiguous && Content.digest(Content.source(group)) == Content.digest(Content.saved(existing))
        group.update!(state: identical ? "duplicate" : "conflict",
          issues: identical ? [] : [ existing == :ambiguous ? "Hay varios registros anteriores para esta identidad; elegí cuál corresponde." : "El registro existente tiene datos diferentes; no se modificó." ])
      end
      group
    end

    private

    def find_customer(data)
      if @customer_cache
        cache_key = [ data["customer_key"], data["address_identity_key"] ]
        return @customer_cache[cache_key] if @customer_cache.key?(cache_key)
        return @customer_cache[cache_key] = find_customer_uncached(data)
      end
      find_customer_uncached(data)
    end

    def find_customer_uncached(data)
      code = data["codigo_cliente"].presence
      if code
        matches = @company.customers.where("lower(external_code) = ?", code.downcase).limit(2).to_a
        return [ nil, "Código de cliente ambiguo" ] if matches.size > 1
        if matches.one?
          customer = matches.first
          if customer_identity(customer) != source_identity(data)
            return [ nil, "El código ya pertenece a un cliente con otros datos" ]
          end
          return [ customer, nil ]
        end
      end
      candidates = @company.customers.where(import_identity_key: data["address_identity_key"]).limit(3).to_a
      matches = candidates.select { |customer| customer_identity(customer) == source_identity(data) }
      return [ nil, "Hay varios clientes con el mismo nombre y dirección" ] if matches.size > 1
      return [ nil, "El cliente existente tiene otro código" ] if matches.one? && code && matches.first.external_code.present? && Normalizer.key(matches.first.external_code) != Normalizer.key(code)
      [ matches.first, nil ]
    end

    def find_driver(data)
      if @driver_cache
        return @driver_cache[data["driver_key"]] if @driver_cache.key?(data["driver_key"])
        return @driver_cache[data["driver_key"]] = find_driver_uncached(data)
      end
      find_driver_uncached(data)
    end

    def find_driver_uncached(data)
      profiles = @company.driver_profiles.where(name_key: data["driver_key"]).limit(2).to_a
      return [ nil, "Repartidor ambiguo" ] if profiles.size > 1
      [ profiles.first, nil ]
    end

    def customer_identity(customer)
      [ customer.name, customer.address, customer.city ].map { |value| Normalizer.key(value) }
    end

    def source_identity(data)
      %w[cliente calle localidad].map { |field| Normalizer.key(data[field]) }
    end

    def commit_group(group)
      data = group.data
      decision = group.decisions
      key = group.group_key
      if (existing = existing_record(group))
        raise ReviewRequired, "Hay varios registros anteriores para esta identidad; elegí cuál corresponde." if existing == :ambiguous
        if Content.digest(Content.source(group)) != Content.digest(Content.saved(existing))
          raise ReviewRequired, "El registro existente cambió o tiene datos diferentes; no se modificó."
        end
        group.update!(state: "duplicate")
        return nil
      end
      customer = if decision["new_customer"]
        nil
      elsif decision["customer_id"].present?
        @company.customers.find(decision["customer_id"])
      else
        match, issue = find_customer(data)
        raise ReviewRequired, issue if issue
        match
      end
      customer ||= @company.customers.create!(name: data["cliente"], address: data["calle"], city: data["localidad"],
        external_code: data["codigo_cliente"].presence, location_verification: "pending")
      if data["codigo_cliente"].present? && customer.external_code.blank?
        customer.update!(external_code: data["codigo_cliente"])
      end
      driver = if decision["new_driver"]
        nil
      elsif decision["driver_profile_id"].present?
        @company.driver_profiles.find(decision["driver_profile_id"])
      else
        match, issue = find_driver(data)
        raise ReviewRequired, issue if issue
        match
      end
      driver ||= @company.driver_profiles.create!(name: data["repartidor"], name_key: data["driver_key"])
      if data["tipo_pedido"] == "pedido_puntual"
        order = @company.delivery_orders.new(customer: customer, driver_profile: driver, import_key: key,
          scheduled_date: Date.iso8601(data["fecha_puntual"]), window_start: data["hora_desde"], window_end: data["hora_hasta"])
        first_row = group.rows.order(:id).first
        raise ReviewRequired, "El pedido no tiene productos" unless first_row
        first_product = product_for(first_row)
        order.delivery_order_items.build(company: @company, product: first_product, description: first_product.name,
          unit: first_product.unit, quantity: first_row.data["cantidad_producto"], position: 0)
        order.save!
        add_items(group, order, except_row_id: first_row.id, start_position: 1)
      else
        schedule = @company.delivery_schedules.new(customer: customer, driver_profile: driver, import_key: key,
          weekday: data["dia_semana"], starts_on: @company.local_date, operation_kind: data["tipo_pedido"],
          window_start: data["hora_desde"], window_end: data["hora_hasta"], visit_order: data["orden_visita"])
        schedule.save!
        add_items(group, schedule) if data["tipo_pedido"] == "pedido_semanal"
      end
      group.update!(state: "imported", customer: customer, driver_profile: driver)
      if !customer.located? && customer.geocoding_requested_at.nil?
        customer.update_columns(geocoding_requested_at: Time.current)
        customer.id
      end
    end

    def add_items(group, parent, except_row_id: nil, start_position: 0)
      rows = group.rows
      rows = rows.where.not(id: except_row_id) if except_row_id
      item_class = parent.is_a?(DeliveryOrder) ? DeliveryOrderItem : DeliveryScheduleItem
      parent_key = parent.is_a?(DeliveryOrder) ? :delivery_order : :delivery_schedule
      position = start_position
      buffer = []
      rows.find_each(batch_size: 200) do |row|
        product = product_for(row)
        item = item_class.new(company: @company, parent_key => parent, product: product,
          description: product.name, unit: product.unit, quantity: row.data["cantidad_producto"], position: position)
        raise ActiveRecord::RecordInvalid, item unless item.valid?
        buffer << item.attributes.except("id", "created_at", "updated_at")
        position += 1
        if buffer.size >= 200
          item_class.insert_all!(buffer)
          buffer.clear
        end
      end
      item_class.insert_all!(buffer) if buffer.any?
    end

    def product_for(row)
      name = row.data["nombre_producto"]
      return @company.products.create!(name: name, unit: "unit") if row.data["new_product"]
      if row.data["product_id"].present?
        selected = @company.products.find(row.data["product_id"])
        unless selected.name_key == Normalizer.key(name) && selected.active? && selected.unit == "unit"
          raise ReviewRequired, "El producto elegido ya no coincide: #{name}"
        end
        return selected
      end
      @product_cache ||= {}
      normalized_name = Normalizer.key(name)
      return @product_cache[normalized_name] if @product_cache.key?(normalized_name)
      matches = @company.products.where(name_key: normalized_name).limit(2).to_a
      raise ReviewRequired, "Producto ambiguo: #{name}" if matches.size > 1
      product = matches.one? && Normalizer.key(matches.first.name) == Normalizer.key(name) ? matches.first : nil
      product ||= @company.products.create!(name: name, unit: "unit")
      raise ReviewRequired, "Producto inactivo: #{name}" unless product.active?
      raise ReviewRequired, "Producto con otra unidad: #{name}" unless product.unit == "unit"
      @product_cache[normalized_name] = product
    end

    def existing_record(group)
      key = group.group_key
      direct = @existing_cache ? @existing_cache[key] :
        (@company.delivery_orders.find_by(import_key: key) || @company.delivery_schedules.find_by(import_key: key))
      return direct if direct
      @legacy_groups_present = OperationImportGroup.where(company_id: @company.id, state: "imported")
        .where("data->>'identity_version' IS NULL").exists? if @legacy_groups_present.nil?
      return nil unless @legacy_groups_present

      # Earlier imports used driver and time in their key. Look up their saved
      # source groups so an old assignment or window is never duplicated.
      data = group.data
      candidates = OperationImportGroup.where(company_id: @company.id, state: "imported")
        .where("data->>'identity_version' IS NULL")
        .where("data->>'customer_key' = ? AND data->>'tipo_pedido' = ?", data["customer_key"], data["tipo_pedido"])
        .where("data->>'fecha_puntual' IS NOT DISTINCT FROM ? AND data->>'dia_semana' IS NOT DISTINCT FROM ?",
          data["fecha_puntual"], data["dia_semana"]&.to_s)
        .pluck(:group_key, :data)
        .select { |_old_key, old_data| Normalizer.key(old_data["referencia_pedido"]) == Normalizer.key(data["referencia_pedido"]) }
        .map(&:first).uniq
      return :ambiguous if candidates.size > 1
      old_key = candidates.first
      return nil unless old_key
      @company.delivery_orders.find_by(import_key: old_key) || @company.delivery_schedules.find_by(import_key: old_key)
    end
  end
end
