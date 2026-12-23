class CustomerProduct < ApplicationRecord
  include TenantScoped

  belongs_to :customer
  belongs_to :product

  validates :product_id, uniqueness: { scope: [ :company_id, :customer_id ] }
  validates :usual_quantity, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 2_147_483_647 }, allow_nil: true
  validates :special_price, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: BigDecimal("9999999999.99") }, allow_nil: true
  validate :same_company
  validate :has_configuration
  validate :historical_quantity_matches
  validate :identity_unchanged, on: :update
  before_destroy :preserve_historical_quantity

  private

  def same_company
    errors.add(:base, "El cliente y el producto deben pertenecer a la misma empresa") if
      customer && product && (customer.company_id != company_id || product.company_id != company_id || !company&.water_delivery?)
  end

  def historical_quantity_matches
    return unless product&.historical_key.present? && customer.present?

    column = "water_usual_#{product.historical_key.delete_prefix('water_')}"
    errors.add(:usual_quantity, "debe coincidir con la cantidad histórica") unless (usual_quantity || 0) == customer.public_send(column)
  end

  def identity_unchanged
    return unless will_save_change_to_customer_id? || will_save_change_to_product_id? || will_save_change_to_company_id?

    errors.add(:base, "No se puede cambiar el cliente, el producto ni la empresa de una configuración")
  end

  def preserve_historical_quantity
    return if destroyed_by_association || product&.historical_key.blank? || customer.nil?
    column = "water_usual_#{product.historical_key.delete_prefix('water_')}"
    return if customer.public_send(column).zero?

    errors.add(:base, "La cantidad histórica debe cambiarse desde el cliente")
    throw :abort
  end

  def has_configuration
    errors.add(:base, "Indicá una cantidad habitual o un precio especial") if usual_quantity.nil? && special_price.nil?
  end
end
