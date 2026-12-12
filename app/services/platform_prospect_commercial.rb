class PlatformProspectCommercial
  class InvalidAction < StandardError; end

  def initialize(prospect, admin:)
    @prospect = prospect
    @admin = admin
  end

  def confirm!(price:, currency:, date:, notes: nil)
    @prospect.with_lock do
      if @prospect.confirmed_sale?
        return false if @prospect.contracted_monthly_price == price.to_s.to_d &&
          @prospect.contracted_currency == currency && @prospect.contracted_on == parse_date(date)
        raise InvalidAction, "La contratación ya está confirmada; corregí el precio desde su acción específica."
      end
      raise InvalidAction, "Vinculá una empresa antes de confirmar la contratación." unless @prospect.company_id
      @prospect.actor = @admin
      @prospect.commercial_change = :confirm
      @prospect.update!(confirmed_sale: true, status: "won", contracted_monthly_price: price,
        contracted_currency: currency, contracted_on: parse_date(date), cancelled_on: nil)
      activity!("sale_confirmed", "Contratación confirmada: #{currency} #{price} mensuales. #{notes}".strip)
      true
    end
  end

  def correct_price!(price:, currency:, notes: nil)
    @prospect.with_lock do
      raise InvalidAction, "Primero confirmá la contratación." unless @prospect.confirmed_sale?
      raise InvalidAction, "Ingresá un precio y moneda válidos." if price.blank? || !currency.in?(PlatformProspect::CURRENCIES)
      old = "#{@prospect.contracted_currency} #{@prospect.contracted_monthly_price}"
      @prospect.commercial_change = :correct_price
      @prospect.assign_attributes(contracted_monthly_price: price, contracted_currency: currency)
      return false unless @prospect.changed?
      @prospect.save!
      activity!("price_correction", "Precio mensual corregido: #{old} → #{currency} #{price}. #{notes}".strip)
    end
  end

  def cancel!(date:, reason: nil)
    @prospect.with_lock do
      raise InvalidAction, "Primero confirmá la contratación." unless @prospect.confirmed_sale?
      return false if @prospect.cancelled_on
      cancellation_date = parse_date(date)
      if @prospect.contracted_on && cancellation_date < @prospect.contracted_on
        raise InvalidAction, "La cancelación no puede preceder a la contratación."
      end
      @prospect.commercial_change = :cancel
      @prospect.update!(cancelled_on: cancellation_date, cancellation_reason: reason)
      activity!("sale_cancelled", "Contratación cancelada desde #{@prospect.cancelled_on}. #{reason}".strip)
      true
    end
  end

  def reactivate!(notes: nil)
    @prospect.with_lock do
      raise InvalidAction, "No hay contratación cancelada." unless @prospect.confirmed_sale? && @prospect.cancelled_on
      @prospect.commercial_change = :reactivate
      @prospect.update!(cancelled_on: nil, cancellation_reason: nil)
      activity!("sale_reactivated", "Contratación reactivada. #{notes}".strip)
    end
  end

  private

  def parse_date(value)
    Date.iso8601(value.to_s)
  rescue Date::Error
    raise InvalidAction, "Ingresá una fecha válida."
  end

  def activity!(kind, description)
    @prospect.activities.create!(platform_admin: @admin, kind: kind, description: description, occurred_at: Time.current)
  end
end
