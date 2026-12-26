class RouteLoadMovement < ApplicationRecord
  include TenantScoped

  PRODUCT_KINDS = %w[initial replenishment customer_return return_to_depot loss breakage adjustment_in adjustment_out].freeze
  CONTAINER_KINDS = %w[container_load container_return loss breakage adjustment_in adjustment_out].freeze

  belongs_to :delivery_route
  belongs_to :actor, class_name: "User"
  belongs_to :product, optional: true
  belongs_to :returnable_container_type, optional: true
  belongs_to :sync_operation, optional: true

  validates :quantity, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 2_147_483_647 }
  validates :origin, presence: true
  validates :reason, presence: true, if: -> { %w[loss breakage adjustment_in adjustment_out].include?(kind) }
  validate :valid_item_and_tenant
  before_update :prevent_changes
  before_destroy :prevent_changes

  private

  def valid_item_and_tenant
    errors.add(:base, "Elegí un producto o un envase.") if product.present? == returnable_container_type.present?
    allowed = product ? PRODUCT_KINDS : CONTAINER_KINDS
    errors.add(:kind, "no corresponde al artículo") unless allowed.include?(kind)
    [ delivery_route, actor, product, returnable_container_type, sync_operation ].compact.each do |record|
      errors.add(:base, "El movimiento pertenece a otra empresa.") if record.company_id != company_id
    end
    if sync_operation && (sync_operation.delivery_route_id != delivery_route_id || sync_operation.user_id != actor_id)
      errors.add(:sync_operation, "no corresponde a esta ruta y responsable")
    end
  end

  def prevent_changes
    errors.add(:base, "Los movimientos de carga no se editan ni se borran.")
    throw :abort
  end
end
