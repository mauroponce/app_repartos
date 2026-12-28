class StopProductLine < ApplicationRecord
  include TenantScoped

  belongs_to :stop
  belongs_to :product
  belongs_to :returnable_container_type, optional: true

  validates :product_id, uniqueness: { scope: [ :company_id, :stop_id ] }
  validates :product_name, presence: true
  validates :sale_unit, inclusion: { in: Product::SALE_UNITS }
  validates :planned_quantity, :delivered_quantity, :pending_quantity,
    numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 2_147_483_647 }
  validates :containers_per_unit, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 2_147_483_647 }, allow_nil: true
  validates :unit_price, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: BigDecimal("9999999999.99") }, allow_nil: true
  validate :same_company
  validate :valid_container_snapshot
  validate :prepared_not_delivered
  validate :additional_not_operational
  attr_accessor :dynamic_closure_write
  validate :legacy_matches_stop
  validate :snapshot_immutable, on: :update
  before_destroy :prevent_direct_destroy

  def subtotal
    return nil if delivered_quantity.positive? && unit_price.nil?

    delivered_quantity * unit_price.to_d
  end

  private

  def prevent_direct_destroy
    return if destroyed_by_association

    errors.add(:base, "Las líneas de una visita no se pueden eliminar")
    throw :abort
  end

  def same_company
    errors.add(:base, "La visita y el producto deben pertenecer a la misma empresa") if
      stop && product && (stop.company_id != company_id || product.company_id != company_id || !company&.water_delivery?)
  end

  def valid_container_snapshot
    if returnable_container_type && returnable_container_type.company_id != company_id
      errors.add(:returnable_container_type, "debe pertenecer a la misma empresa")
    end
    return unless container_snapshot_known?
    if returnable_container_type_id.nil? != containers_per_unit.nil? || (containers_per_unit.present? && (!containers_per_unit.is_a?(Integer) || containers_per_unit <= 0))
      errors.add(:base, "La configuración congelada de envases es inválida")
    end
  end

  def prepared_not_delivered
    errors.add(:base, "El producto todavía no está habilitado para el reparto") if !operational? && (delivered_quantity.to_i.positive? || pending_quantity.to_i.positive?)
  end

  def additional_not_operational
    if operational? && product && (product.historical_key.blank? || stop&.catalog_only?) && !dynamic_closure_write
      errors.add(:base, "El producto todavía no está habilitado para el reparto")
    end
  end

  def legacy_matches_stop
    return if product&.historical_key.blank? || stop.nil? || stop.catalog_only?

    size = product.historical_key.delete_prefix("water_")
    expected = [ stop.public_send("water_planned_#{size}"), stop.public_send("water_delivered_#{size}"),
      stop.public_send("water_pending_#{size}_count"), stop.public_send("water_unit_price_#{size}") ]
    unless operational? && [ planned_quantity, delivered_quantity, pending_quantity, unit_price ] == expected
      errors.add(:base, "La línea histórica debe coincidir con la visita")
    end
  end

  def snapshot_immutable
    if will_save_change_to_product_name? || will_save_change_to_sale_unit? || will_save_change_to_product_id? || will_save_change_to_stop_id? || will_save_change_to_company_id? ||
        will_save_change_to_returnable_container_type_id? || will_save_change_to_containers_per_unit? || will_save_change_to_container_snapshot_known? ||
        ((product&.historical_key.blank? || stop&.catalog_only?) && will_save_change_to_unit_price?)
      errors.add(:base, "La identificación histórica de la línea no se puede modificar")
    end
  end
end
