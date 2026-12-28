module Products
  class UpdateCatalog
    class InvalidInput < StandardError; end
    MAX_PRICE = BigDecimal("9999999999.99")

    def self.money(value, allow_nil: false)
      text = value.to_s.strip
      return nil if text.empty? && allow_nil
      raise InvalidInput, "Ingresá un importe válido con hasta dos decimales." unless text.match?(/\A\d{1,10}(?:[.,]\d{1,2})?\z/)

      BigDecimal(text.tr(",", "."))
    end

    def self.percentage(value)
      text = value.to_s.strip
      return nil if text.empty?
      raise InvalidInput, "Ingresá un porcentaje válido entre -100 y 10000." unless text.match?(/\A-?\d{1,5}(?:[.,]\d{1,2})?\z/)

      amount = BigDecimal(text.tr(",", "."))
      raise InvalidInput, "Ingresá un porcentaje válido entre -100 y 10000." if amount < -100 || amount > 10000
      amount
    end

    def self.save_product!(company:, product:, attributes:)
      company.with_lock do
        attrs = attributes.to_h.symbolize_keys
        if product.persisted? && product.active? && attrs.key?(:active) && !ActiveModel::Type::Boolean.new.cast(attrs[:active]) && pending_visits?(company: company, product: product)
          raise InvalidInput, "No podés desactivar un producto con visitas pendientes."
        end
        price = money(attrs.delete(:price), allow_nil: product.historical_key.present?)
        if product.historical_key.present?
          size = product.historical_key.delete_prefix("water_")
          if attrs.key?(:active) && ActiveModel::Type::Boolean.new.cast(attrs[:active]) != product.active?
            raise InvalidInput, "Configurá el precio antes de activar el producto." if !product.active? && price.nil?
            company.update!("water_price_#{size}" => price, "water_#{size}_enabled" => attrs.delete(:active))
          else
            attrs.delete(:active)
            company.update!("water_price_#{size}" => price)
          end
          product.reload
        else
          attrs[:price] = price
        end
        product.update!(attrs)
      end
    end

    def self.pending_visits?(company:, product:)
      pending = company.stops.where(status: "pending")
      return true if pending.joins(:stop_product_lines).where(stop_product_lines: { product_id: product.id }).exists?
      return false if product.historical_key.blank?

      pending.where(product.historical_key == "water_20l" ? "water_planned_20l > 0" : "water_planned_12l > 0").exists?
    end

    def self.update_prices!(company:, changes:, active_only: false)
      raise InvalidInput, "Seleccioná al menos un producto." if changes.empty?

      company.with_lock do
        products = company.products.where(id: changes.keys).order(:id).lock.index_by { |p| p.id.to_s }
        raise ActiveRecord::RecordNotFound unless products.size == changes.size

        company_changes = {}
        changes.each do |id, values|
          product = products.fetch(id)
          raise InvalidInput, "El estado de un producto cambió mientras revisabas. Volvé a intentar." if active_only && !product.active?
          old_price = money(values.fetch(:old_price), allow_nil: true)
          new_price = money(values.fetch(:new_price))
          raise InvalidInput, "Los precios cambiaron mientras revisabas. Volvé a intentar." unless product.price == old_price
          if product.historical_key.present?
            company_changes["water_price_#{product.historical_key.delete_prefix('water_')}"] = new_price
          else
            product.update!(price: new_price)
          end
        end
        company.update!(company_changes) if company_changes.any?
      end
    end
  end
end
