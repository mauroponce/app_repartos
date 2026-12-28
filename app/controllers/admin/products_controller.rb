module Admin
  class ProductsController < BaseController
    before_action :require_water_profile!
    before_action :set_product, only: %i[edit update toggle]

    def index
      @total = current_company.products.count
      @active_count = current_company.products.where(active: true).count
      @products = current_company.products.order(active: :desc, name: :asc)
      @products = @products.where("products.name ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(params[:q].to_s.strip)}%") if params[:q].present?
      @products = @products.where(active: params[:status] == "active") if %w[active inactive].include?(params[:status])
    end

    def new
      @product = current_company.products.new(active: true, sale_unit: "unit")
      load_containers
      render layout: false if turbo_frame_request?
    end

    def create
      @product = current_company.products.new
      persist_product(:new)
    end

    def edit
      load_containers
      render layout: false if turbo_frame_request?
    end

    def update
      persist_product(:edit)
    end

    def toggle
      Products::UpdateCatalog.save_product!(company: current_company, product: @product,
        attributes: { price: @product.price, active: !@product.active? })
      redirect_to admin_products_path, notice: "Estado actualizado."
    rescue Products::UpdateCatalog::InvalidInput, ActiveRecord::RecordInvalid => e
      redirect_to admin_products_path, alert: e.message
    end

    def prices
      @products = current_company.products.where(active: true).where.not(price: nil).order(:name)
      render layout: false if turbo_frame_request?
    end

    def preview_prices
      if params[:bulk_percentage].present?
        percentage = Products::UpdateCatalog.percentage(params[:bulk_percentage])
        raise Products::UpdateCatalog::InvalidInput, "Ingresá un porcentaje distinto de cero." if percentage.zero?
        @changes = current_company.products.where(active: true).where.not(price: nil).order(:name).map do |product|
          new_price = (product.price * (1 + percentage / 100)).round(2, BigDecimal::ROUND_HALF_UP)
          raise Products::UpdateCatalog::InvalidInput, "El precio supera el máximo permitido." if new_price > Products::UpdateCatalog::MAX_PRICE
          { product: product, old_price: product.price, new_price: new_price }
        end
        raise Products::UpdateCatalog::InvalidInput, "No hay productos activos con precio." if @changes.empty?
        return render :preview_prices, layout: !turbo_frame_request?
      end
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
      render :preview_prices, layout: !turbo_frame_request?
    rescue Products::UpdateCatalog::InvalidInput => e
      redirect_to prices_admin_products_path(q: params[:q], status: params[:status]), alert: e.message
    end

    def update_prices
      Products::UpdateCatalog.update_prices!(company: current_company, changes: bulk_price_changes,
        active_only: params[:active_only] == "1")
      redirect_to index_path, notice: "Precios actualizados."
    rescue Products::UpdateCatalog::InvalidInput, ActiveRecord::RecordInvalid, KeyError => e
      redirect_to prices_admin_products_path(q: params[:q], status: params[:status]), alert: e.message
    end

    private

    def load_containers
      @containers = current_company.returnable_container_types.order(:name)
    end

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

    def product_params
      params.require(:product).permit(:name, :price, :sale_unit, :returnable_container_type_id, :containers_per_unit, :position, :active)
    end

    def persist_product(template)
      attrs = product_params
      new_container_name = params.dig(:product, :new_container_name).to_s.strip
      creating_container = attrs[:returnable_container_type_id] == "__new__"
      attrs.delete(:returnable_container_type_id) if creating_container
      if creating_container && new_container_name.blank?
        raise Products::UpdateCatalog::InvalidInput, "Ingresá el nombre del nuevo tipo de envase."
      end
      if @product.historical_key.present?
        forbidden = attrs.slice(:sale_unit, :returnable_container_type_id, :containers_per_unit)
        raise Products::UpdateCatalog::InvalidInput, "Los envases históricos no se pueden cambiar." if forbidden.present? || new_container_name.present?
      elsif attrs[:returnable_container_type_id].present?
        current_company.returnable_container_types.find(attrs[:returnable_container_type_id])
      end
      if new_container_name.present?
        raise Products::UpdateCatalog::InvalidInput, "Elegí crear un nuevo tipo de envase." unless creating_container
        raise Products::UpdateCatalog::InvalidInput, "El nombre del envase es demasiado largo." if new_container_name.length > 100
      end
      current_company.with_lock do
        attrs[:returnable_container_type_id] = current_company.returnable_container_types.create!(name: new_container_name).id if new_container_name.present?
        Products::UpdateCatalog.save_product!(company: current_company, product: @product, attributes: attrs)
      end
      redirect_to index_path, notice: "Producto guardado."
    rescue Products::UpdateCatalog::InvalidInput, ActiveRecord::RecordInvalid => e
      @product.errors.add(:base, e.message) if @product.errors.empty?
      load_containers
      render template, status: :unprocessable_entity, layout: !turbo_frame_request?
    end

    def index_path
      admin_products_path(q: params[:q].presence, status: params[:status].presence)
    end
  end
end
