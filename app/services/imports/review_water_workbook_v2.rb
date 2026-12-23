module Imports
  # Revisión informativa integral; la confirmación sigue deshabilitada.
  class ReviewWaterWorkbookV2
    Preview = Data.define(:clients, :products, :container_types, :consumptions, :monetary_openings, :container_openings, :routes, :warnings, :errors, :complete, :reference_date) do
      def partial? = !complete
      def complete? = complete
      def valid? = complete && errors.empty?
      def confirmable? = false
      def special_prices = consumptions.select { |row| !row[:proposed][:special_price].nil? || !row[:existing][:special_price].nil? }
      def rows = clients + products + container_types + consumptions + monetary_openings + container_openings + routes
      def creates = rows.select { |row| row[:action] == :create }
      def updates = rows.select { |row| row[:action] == :update }
      def unchanged = rows.select { |row| row[:action] == :unchanged }
      def conflicts = rows.select { |row| row[:action] == :conflict }
    end

    CUSTOMER_FIELDS = { "Código cliente" => :external_code, "Nombre" => :name, "Teléfono" => :phone,
      "Calle" => :street, "Altura" => :street_number, "Detalles del domicilio" => :address_details, "Observaciones" => :notes }.freeze
    PRODUCT_FIELDS = { "Código producto" => :external_code, "Nombre" => :name, "Unidad de venta" => :sale_unit,
      "Precio en ARS" => :price, "Activo" => :active, "Identidad histórica" => :historical_key,
      "Envases por unidad de venta" => :containers_per_unit }.freeze
    CONTAINER_FIELDS = { "Código tipo de envase" => :external_code, "Nombre" => :name, "Identidad histórica" => :historical_key }.freeze
    MAX_PRICE = BigDecimal("9999999999.99")

    def initialize(company:, parsed:, reference_date: Date.current)
      @company, @parsed, @reference_date = company, parsed, reference_date
      raise ArgumentError, "La fecha de referencia debe ser válida." unless reference_date.instance_of?(Date)
    end

    def call
      @errors = @parsed.errors.dup
      @warnings = [ { sheet: "ARCHIVO", row: 1, column: "Revisión", value: nil,
        message: "La confirmación de importaciones V2 todavía no está habilitada." } ]
      return preview([], [], []) if @errors.any?
      @company = Company.find_by(id: @company.id) if @company&.id
      unless @company&.persisted? && @company.water_delivery?
        add_error("ARCHIVO", 1, "Empresa", nil, "La empresa debe ser de reparto de agua.")
        return preview([], [], [])
      end

      @localities = @company.service_localities.group_by(&:normalized_name)
      @locality_ids = @localities.values.flatten.map(&:id).to_set
      @customers = @company.customers.reload.to_a
      @customers_by_code = @customers.index_by(&:external_code)
      @customers_by_identity = @customers.group_by do |customer|
        [ normalized(customer.name), normalized(customer.street), customer.locality_id ]
      end
      @identity_indexes = {}
      @uncoded_names = {}
      @products = @company.products.includes(:returnable_container_type).reload.to_a
      @containers = @company.returnable_container_types.reload.to_a
      clients = @parsed.clients.map { |row| review_customer(row) }
      check_duplicate_customers(clients)
      containers = @parsed.container_types.map { |row| review_container(row) }
      @container_rows = containers.group_by { |item| item[:proposed][:external_code] }
      products = @parsed.products.map { |row| review_product(row) }
      details = ReviewWaterWorkbookV2Details.new(company: @company, parsed: @parsed, clients: clients,
        products: products, containers: containers, errors: @errors, reference_date: @reference_date).call
      preview(clients, products, containers, details: details)
    end

    private

    def preview(clients, products, containers, details: nil)
      Preview.new(clients: clients, products: products, container_types: containers,
        consumptions: details&.dig(:consumptions) || [], monetary_openings: details&.dig(:monetary_openings) || [],
        container_openings: details&.dig(:container_openings) || [], routes: details&.dig(:routes) || [],
        warnings: @warnings, errors: @errors, complete: !details.nil?, reference_date: @reference_date)
    end

    def review_customer(row)
      sheet = "CLIENTES"
      proposed = mapped(row, CUSTOMER_FIELDS)
      proposed.transform_values! { |value| value.nil? ? nil : value.to_s }
      record = @customers_by_code[proposed[:external_code]] if proposed[:external_code].present?
      item = new_item(sheet, row, record, proposed, CUSTOMER_FIELDS.values + [ :locality_id ])
      conflict(item, "Código cliente", proposed[:external_code], "El código es obligatorio.") if proposed[:external_code].blank?
      locality = resolve_locality(item, row, record)
      item[:proposed][:locality_id] = locality&.id if row[:data]["Localidad"].present?
      item[:effective] = effective(item[:existing], item[:proposed])
      item[:references][:locality_id] = item[:effective][:locality_id]
      values = item[:effective]
      [ [ :name, "Nombre" ], [ :street, "Calle" ], [ :locality_id, "Localidad" ] ].each do |key, column|
        conflict(item, column, values[key], "El dato es necesario para crear o actualizar el cliente.") if values[key].blank?
      end
      validate_lengths(item, CUSTOMER_FIELDS, external_code: 255, name: 120, phone: 255, street: 140, street_number: 255, address_details: 255)
      if values.values_at(:name, :street, :locality_id).all?(&:present?)
        key = [ normalized(values[:name]), normalized(values[:street]), values[:locality_id] ]
        ambiguous = @customers_by_identity.fetch(key, []).any? do |customer|
          customer.id != record&.id && (values[:street_number].nil? || customer.street_number.nil? ||
            normalized(customer.street_number) == normalized(values[:street_number]))
        end
        conflict(item, "Código cliente", proposed[:external_code], "Existe otro cliente con una identidad coincidente; revisalo manualmente.") if ambiguous
      end
      item[:address_changed] = record.present? && %i[street street_number locality_id].any? { |key| item[:existing][key] != values[key] }
      finish(item)
    end

    def resolve_locality(item, row, record)
      raw = row[:data]["Localidad"]
      if raw.nil?
        locality = record&.locality
        if locality && !@locality_ids.include?(locality.id)
          conflict(item, "Localidad", locality.name, "La localidad existente no pertenece al área de la empresa.")
        end
        return locality
      end
      matches = @localities[Locality.normalize_text(raw)] || []
      return matches.first if matches.one?
      conflict(item, "Localidad", raw, "La localidad no pertenece al catálogo de la empresa o es ambigua.")
      nil
    end

    def check_duplicate_customers(clients)
      candidates = clients.select { |item| %i[create update unchanged].include?(item[:action]) }
      candidates.group_by do |item|
        values = item[:effective]
        [ normalized(values[:name]), normalized(values[:street]), values[:locality_id] ]
      end.each_value do |matches|
        next if matches.one?
        groups = if matches.any? { |item| item[:effective][:street_number].nil? }
          [ matches ]
        else
          matches.group_by { |item| normalized(item[:effective][:street_number]) }.values
        end
        groups.select(&:many?).flatten.each do |item|
          conflict(item, "Código cliente", item[:proposed][:external_code], "Hay otra fila con la misma identidad; revisala manualmente.")
          item[:action] = :conflict
        end
      end
    end

    def review_container(row)
      proposed = mapped(row, CONTAINER_FIELDS)
      proposed[:name] = proposed[:name].to_s unless proposed[:name].nil?
      record, identity_error = resolve_identity(@containers, proposed)
      item = new_item("TIPOS_DE_ENVASE", row, record, proposed, CONTAINER_FIELDS.values)
      conflict(item, "Código tipo de envase", proposed[:external_code], "El código es obligatorio.") if proposed[:external_code].blank?
      conflict(item, "Código tipo de envase", proposed[:external_code], identity_error) if identity_error
      check_ambiguous_name(item, @containers, record, proposed[:name], "Código tipo de envase")
      conflict(item, "Nombre", item[:effective][:name], "El nombre es obligatorio.") if item[:effective][:name].blank?
      validate_lengths(item, CONTAINER_FIELDS, external_code: 255, name: 255)
      finish(item)
    end

    def review_product(row)
      proposed = mapped(row, PRODUCT_FIELDS)
      proposed[:name] = proposed[:name].to_s unless proposed[:name].nil?
      record, identity_error = resolve_identity(@products, proposed)
      item = new_item("PRODUCTOS", row, record, proposed, PRODUCT_FIELDS.values + [ :returnable_container_type_id ])
      conflict(item, "Código producto", proposed[:external_code], "El código es obligatorio.") if proposed[:external_code].blank?
      conflict(item, "Código producto", proposed[:external_code], identity_error) if identity_error
      check_ambiguous_name(item, @products, record, proposed[:name], "Código producto")
      data = row[:data]
      container_code = data["Código tipo de envase"]
      linked = resolve_container_row(item, container_code) if container_code
      item[:container_change] = linked.present? && (linked[:record_id].nil? || linked[:record_id] != record&.returnable_container_type_id)
      item[:proposed][:returnable_container_type_id] = linked[:record_id] if linked
      item[:proposed][:returnable_container_type_code] = container_code if container_code
      item[:effective] = effective(item[:existing], item[:proposed])
      item[:effective][:returnable_container_type_id] = linked[:record_id] if linked
      item[:effective][:returnable_container_type_code] = container_code if container_code
      item[:references].merge!(container_code: container_code, container_type_id: item[:effective][:returnable_container_type_id])
      if record.nil? && container_code.nil? && data["Envases por unidad de venta"].nil?
        item[:effective][:containers_per_unit] = Product.new.containers_per_unit
      end
      validate_product(item, record, linked, container_code, data["Envases por unidad de venta"])
      finish(item)
    end

    def validate_product(item, record, linked, container_code, count)
      value = item[:effective]
      conflict(item, "Nombre", value[:name], "El nombre es obligatorio.") if value[:name].blank?
      validate_lengths(item, PRODUCT_FIELDS, external_code: 255, name: 255)
      conflict(item, "Unidad de venta", value[:sale_unit], "Indicá unit, pack o crate.") unless Product::SALE_UNITS.include?(value[:sale_unit])
      if value[:price].nil? && value[:historical_key].blank?
        conflict(item, "Precio en ARS", nil, "El precio es obligatorio para un producto no histórico.")
      elsif value[:price] && (value[:price] < 0 || value[:price] > MAX_PRICE)
        conflict(item, "Precio en ARS", value[:price], "El precio está fuera del rango admitido.")
      end
      conflict(item, "Activo", nil, "Indicá si el producto está activo.") if value[:active].nil?
      previous_type = record&.returnable_container_type_id
      type_present = container_code.present? || previous_type.present?
      if (container_code.present? && count.nil? && previous_type.nil?) || (count.present? && !type_present)
        conflict(item, "Envases por unidad de venta", count, "La configuración parcial de envases no se puede resolver.")
      end
      if type_present && (value[:containers_per_unit].nil? || value[:containers_per_unit].to_i <= 0)
        conflict(item, "Envases por unidad de venta", value[:containers_per_unit], "Indicá una cantidad positiva de envases.")
      end
      if linked && linked[:action] == :conflict
        conflict(item, "Código tipo de envase", container_code, "El tipo de envase tiene conflictos en este lote.")
      end
      return if value[:historical_key].blank?

      historical = value[:historical_key]
      suffix = historical.delete_prefix("water_")
      expected_type = linked ? linked[:effective][:historical_key] : record&.returnable_container_type&.historical_key
      expected_price = @company.public_send("water_price_#{suffix}")
      expected_active = @company.public_send("water_#{suffix}_enabled")
      unless value[:sale_unit] == "unit" && value[:containers_per_unit] == 1 && expected_type == historical &&
          value[:price] == expected_price && value[:active] == expected_active
        conflict(item, "Identidad histórica", historical, "El producto histórico debe coincidir con la configuración de la empresa y su envase histórico.")
      end
    end

    def resolve_container_row(item, code)
      matches = @container_rows.fetch(code, [])
      if matches.one?
        matches.first
      else
        conflict(item, "Código tipo de envase", code, "El tipo de envase no existe en el archivo o es ambiguo.")
        nil
      end
    end

    def validate_lengths(item, fields, limits)
      limits.each do |key, limit|
        value = item[:effective][key]
        next if value.nil? || value.to_s.length <= limit
        conflict(item, fields.key(key), value, "El valor supera #{limit} caracteres.")
      end
    end

    def resolve_identity(records, proposed)
      code = proposed[:external_code]
      historical = proposed[:historical_key]
      indexes = (@identity_indexes[records.object_id] ||= { codes: records.index_by(&:external_code), histories: records.index_by(&:historical_key) })
      by_code = indexes[:codes][code] if code
      by_history = indexes[:histories][historical] if historical
      if by_code && historical && by_code.historical_key != historical
        return [ by_code, "El código y la identidad histórica no corresponden al mismo registro." ]
      end
      if by_history && by_history.external_code.present? && by_history.external_code != code
        return [ by_history, "La identidad histórica ya está vinculada a otro código." ]
      end
      [ by_code || by_history, nil ]
    end

    def check_ambiguous_name(item, records, record, name, column)
      return if record || name.blank?
      names = (@uncoded_names[records.object_id] ||= records.select { |candidate| candidate.external_code.blank? }.group_by { |candidate| normalized(candidate.name) })
      if names.key?(normalized(name))
        conflict(item, column, item[:proposed][:external_code], "Existe un registro sin código con el mismo nombre; revisalo manualmente.")
      end
    end

    def mapped(row, fields)
      fields.to_h { |header, key| [ key, row[:data][header] ] }
    end

    def new_item(sheet, row, record, proposed, fields)
      existing = fields.to_h { |field| [ field, record&.public_send(field) ] }
      { sheet: sheet, row_number: row[:row_number], record_id: record&.id, existing: existing,
        proposed: proposed, effective: effective(existing, proposed), references: { updated_at: record&.updated_at }, errors: [], warnings: [], action: nil,
        explicit_code_binding: record.present? && record.external_code.nil? && proposed[:external_code].present? }
    end

    def effective(existing, proposed)
      existing.merge(proposed.reject { |_key, value| value.nil? })
    end

    def finish(item)
      item[:action] = if item[:errors].any?
        :conflict
      elsif item[:record_id].nil?
        :create
      elsif item[:container_change] || item[:existing].any? { |key, value| item[:effective][key] != value }
        :update
      else
        :unchanged
      end
      item
    end

    def conflict(item, column, value, message)
      error = add_error(item[:sheet], item[:row_number], column, value, message)
      item[:errors] << error
    end

    def add_error(sheet, row, column, value, message)
      entry = { sheet: sheet, row: row, column: column, value: value, message: message }
      @errors << entry
      entry
    end

    def normalized(value)
      Locality.normalize_text(value)
    end
  end
end
