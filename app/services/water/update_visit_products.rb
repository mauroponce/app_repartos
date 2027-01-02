module Water
  class UpdateVisitProducts
    Invalid = Class.new(StandardError)

    def initialize(company:, stop:, actor:, version:, rows:)
      @company, @stop, @actor, @version, @rows = company, stop, actor, version, rows
    end

    def call
      raise Invalid, "No podés modificar los productos de esta visita." unless
        @company.water_delivery? && @stop.company_id == @company.id && @actor.admin? && @actor.company_id == @company.id

      changed = false
      ActiveRecord::Base.transaction do
        @stop.lock!
        raise Invalid, "La visita ya no está pendiente." unless @stop.status == "pending"

        @stop.customer.lock!
        raise Invalid, "La visita cambió; revisá los productos y volvé a guardar." unless @version == @stop.water_visit_version

        quantities, products, existing = prepared_rows
        legacy = { 20 => 0, 12 => 0 }
        products.each do |id, product|
          next if product.historical_key.blank? || @stop.catalog_only?

          size = product.historical_key.delete_prefix("water_").delete_suffix("l").to_i
          legacy[size] = quantities.fetch(id)
        end
        legacy_changed = !@stop.catalog_only? && legacy.any? { |size, quantity| @stop.public_send("water_planned_#{size}l") != quantity }
        line_changes = existing.filter_map do |id, line|
          next if line.operational?
          next if line.product.historical_key.present? && !@stop.catalog_only?
          next if line.planned_quantity == quantities.fetch(id, 0)

          [ line, quantities.fetch(id, 0) ]
        end
        additions = products.reject { |id, product| existing.key?(id) || (product.historical_key.present? && !@stop.catalog_only?) }
        changed = legacy_changed || line_changes.any? || additions.any?
        next unless changed

        updates = { water_plan_source: "manual" }
        if legacy_changed
          updates.merge!(water_planned_20l: legacy[20], water_planned_12l: legacy[12],
            amount_to_collect: legacy.sum { |size, quantity| quantity * @stop.public_send("water_unit_price_#{size}l").to_d })
        end
        @stop.update!(updates) if legacy_changed || @stop.water_plan_source != "manual"
        line_changes.each { |line, quantity| line.update!(planned_quantity: quantity) }
        additions.each do |id, product|
          price = CustomerProducts::PriceResolver.call(customer: @stop.customer, product: product)
          raise Invalid, "#{product.name} no tiene precio configurado." if price.nil?

          @stop.stop_product_lines.create!(company: @company, product: product, product_name: product.name,
            sale_unit: product.sale_unit, planned_quantity: quantities.fetch(id), unit_price: price,
            returnable_container_type_id: product.returnable_container_type_id,
            containers_per_unit: product.returnable_container_type_id ? 1 : nil,
            container_snapshot_known: true, operational: false, requested: false)
        end
        @stop.touch
      end
      DriverSync::BroadcastTrackingUpdate.after_commit(delivery_route: @stop.delivery_route, stop: @stop) if changed && @stop.delivery_route
      changed
    end

    private

    def prepared_rows
      unless @rows.is_a?(Array) && @rows.size <= 20 && @rows.all? { |row| row.is_a?(Hash) || row.is_a?(ActionController::Parameters) }
        raise Invalid, "Elegí hasta veinte productos válidos para esta visita."
      end
      quantities = {}
      products = {}
      existing = @stop.stop_product_lines.includes(:product).index_by { |line| line.product_id.to_s }
      @rows.each do |row|
        id = (row[:product_id] || row["product_id"]).to_s
        quantity = (row[:quantity] || row["quantity"]).to_s
        unless id.match?(/\A[1-9]\d{0,18}\z/) && quantity.match?(/\A[1-9]\d{0,9}\z/) && quantity.to_i <= 2_147_483_647
          raise Invalid, "Elegí productos con cantidades enteras mayores que cero."
        end
        raise Invalid, "No repitas productos en la visita." if quantities.key?(id)

        line = existing[id]
        product = line&.product || @company.products.current.lock.find_by(id: id)
        raise Invalid, "Seleccioná un producto de esta empresa." unless product
        if product.historical_key.present? && !@stop.catalog_only?
          size = product.historical_key.delete_prefix("water_").delete_suffix("l").to_i
          raise Invalid, "El formato de agua ya no está habilitado." unless @company.water_sizes.include?(size)
          raise Invalid, "La visita no tiene precio para #{product.name}." if @stop.public_send("water_unit_price_#{size}l").nil?
        elsif line&.operational? || (line.nil? && !@stop.dynamic_delivery_required?)
          raise Invalid, "Este producto no se puede agregar a la visita."
        end
        quantities[id] = quantity.to_i
        products[id] = product
      end
      [ quantities, products, existing ]
    end
  end
end
