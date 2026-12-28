module Admin
  class ProductsController < BaseController
    before_action :require_water_profile!
    before_action :set_product, only: %i[edit update toggle]

    def index
      @products = current_company.products.includes(:returnable_container_type).order(active: :desc, position: :asc, name: :asc)
      @products = @products.where("products.name ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(params[:q].to_s.strip)}%") if params[:q].present?
      @products = @products.where(active: params[:status] == "active") if %w[active inactive].include?(params[:status])
    end

    def new
      @product = current_company.products.new
      load_containers
    end

    def create
      @product = current_company.products.new
      persist_product(:new)
    end

    def edit
      load_containers
    end

    def update
      persist_product(:edit)
    end

    def toggle
      if @product.historical_key.present?
        return redirect_to admin_products_path, alert: "El estado de este producto se administra desde Configuración." unless current_company.water_catalog_only?
        size = @product.historical_key.delete_prefix("water_")
        if @product.active? && (current_company.stops.where(status: "pending").joins(:stop_product_lines)
            .where(stop_product_lines: { product_id: @product.id }).where("stop_product_lines.planned_quantity > 0").exists? ||
            current_company.stops.where(status: "pending").where("water_planned_#{size} > 0").exists?)
          return redirect_to admin_products_path, alert: "No podés desactivar un producto con visitas pendientes."
        end
        return redirect_to admin_products_path, alert: "Configurá el precio antes de activar el producto." if !@product.active? && @product.price.nil?

        current_company.update!("water_#{size}_enabled" => !@product.active?)
        return redirect_to admin_products_path, notice: "Estado actualizado."
      end

      @product.update!(active: !@product.active?)
      redirect_to admin_products_path, notice: "Estado actualizado."
    end

    def prices
      @products = current_company.products.order(active: :desc, position: :asc, name: :asc)
    end

    def preview_prices
      selected = Array(params[:product_ids]).map(&:to_s).uniq
      raise Products::UpdateCatalog::InvalidInput, "Seleccioná al menos un producto." if selected.empty?
      products = current_company.products.where(id: selected).index_by { |product| product.id.to_s }
      raise ActiveRecord::RecordNotFound unless products.size == selected.size

      percentage = Products::UpdateCatalog.percentage(params[:percentage])
      @changes = selected.map do |id|
        product = products.fetch(id)
        price = Products::UpdateCatalog.money(params.dig(:prices, id))
        price = (price * (1 + percentage / 100)).round(2, BigDecimal::ROUND_HALF_UP) if percentage
        raise Products::UpdateCatalog::InvalidInput, "El precio supera el máximo permitido." if price > Products::UpdateCatalog::MAX_PRICE
        { product: product, old_price: product.price, new_price: price }
      end
      render :preview_prices
    rescue Products::UpdateCatalog::InvalidInput => e
      redirect_to prices_admin_products_path, alert: e.message
    end

    def update_prices
      Products::UpdateCatalog.update_prices!(company: current_company, changes: bulk_price_changes)
      redirect_to admin_products_path, notice: "Precios actualizados."
    rescue Products::UpdateCatalog::InvalidInput, ActiveRecord::RecordInvalid, KeyError => e
      redirect_to prices_admin_products_path, alert: e.message
    end

    private

    def bulk_price_changes
      entries = params[:changes]
      unless entries.is_a?(ActionController::Parameters) && entries.present?
        raise Products::UpdateCatalog::InvalidInput, "Indicá los precios de los productos."
      end

      entries.each_pair.to_h do |id, values|
        valid_id = id.match?(/\A[1-9]\d{0,18}\z/) && id.to_i <= 9_223_372_036_854_775_807
        valid_fields = values.is_a?(ActionController::Parameters) && values.keys.sort == %w[new_price old_price]
        unless valid_id && valid_fields
          raise Products::UpdateCatalog::InvalidInput, "Los datos de actualización de precios son inválidos."
        end

        permitted = values.permit(:old_price, :new_price)
        old_price = permitted[:old_price]
        new_price = permitted[:new_price]
        unless permitted.keys.sort == %w[new_price old_price] &&
            (old_price.nil? || old_price.is_a?(String) || old_price.is_a?(Numeric)) &&
            (new_price.is_a?(String) || new_price.is_a?(Numeric))
          raise Products::UpdateCatalog::InvalidInput, "Los precios deben ser importes válidos."
        end
        [ id, { old_price: old_price, new_price: new_price } ]
      end
    end

    def set_product
      @product = current_company.products.find(params[:id])
    end

    def load_containers
      @containers = current_company.returnable_container_types.order(:name)
    end

    def product_params
      params.require(:product).permit(:name, :price, :sale_unit, :returnable_container_type_id, :containers_per_unit, :position, :active)
    end

    def persist_product(template)
      attrs = product_params
      if @product.historical_key.present?
        forbidden = attrs.slice(:sale_unit, :returnable_container_type_id, :containers_per_unit, :active)
        raise Products::UpdateCatalog::InvalidInput, "Los bidones históricos se configuran desde la empresa." if forbidden.present?
      elsif attrs[:returnable_container_type_id].present?
        current_company.returnable_container_types.find(attrs[:returnable_container_type_id])
      end
      Products::UpdateCatalog.save_product!(company: current_company, product: @product, attributes: attrs)
      redirect_to admin_products_path, notice: "Producto guardado."
    rescue Products::UpdateCatalog::InvalidInput, ActiveRecord::RecordInvalid => e
      @product.errors.add(:base, e.message) if @product.errors.empty?
      load_containers
      render template, status: :unprocessable_entity
    end
  end
end
