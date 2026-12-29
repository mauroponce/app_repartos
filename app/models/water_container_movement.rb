class WaterContainerMovement < ApplicationRecord
  include TenantScoped

  belongs_to :customer
  belongs_to :stop, optional: true
  belongs_to :water_closure_correction, optional: true
  belongs_to :sync_operation, optional: true
  belongs_to :actor, class_name: "User", optional: true
  belongs_to :returnable_container_type, optional: true

  before_validation :assign_legacy_type, on: :create
  validates :size_liters, inclusion: { in: [ 12, 20 ] }, allow_nil: true
  validates :kind, inclusion: { in: %w[initial closure correction balance_correction] }
  validates :balance_before, :balance_after, numericality: { only_integer: true }
  validate :pending_movement_kind
  validate :same_company
  validate :valid_container_type
  before_update :prevent_changes
  before_destroy :prevent_changes, unless: -> { destroyed_by_association.present? }

  private

  def pending_movement_kind
    if !applied_to_balance? && !%w[closure correction].include?(kind)
      errors.add(:applied_to_balance, "requiere un movimiento de visita")
    end
  end

  def assign_legacy_type
    return unless company&.water_delivery? && size_liters.present? && returnable_container_type.nil?
    self.returnable_container_type = company.returnable_container_types.find_by(historical_key: "water_#{size_liters}l")
  end

  def valid_container_type
    if company&.water_delivery?
      if returnable_container_type.nil? || returnable_container_type.company_id != company_id
        errors.add(:returnable_container_type, "debe pertenecer a la empresa")
      elsif returnable_container_type.historical_key.present?
        expected = returnable_container_type.historical_key.delete_prefix("water_").delete_suffix("l").to_i
        errors.add(:size_liters, "no coincide con el envase histórico") unless size_liters == expected
      elsif size_liters.present?
        errors.add(:size_liters, "no corresponde a este envase")
      end
    elsif size_liters.nil?
      errors.add(:size_liters, "debe indicar un tamaño histórico")
    end
  end

  def prevent_changes
    errors.add(:base, "Los movimientos de envases no se editan ni se borran")
    throw :abort
  end

  def same_company
    if water_closure_correction && (water_closure_correction.company_id != company_id || water_closure_correction.stop_id != stop_id)
      errors.add(:water_closure_correction, "debe corresponder a la empresa y a la visita")
    end
    errors.add(:customer, "debe pertenecer a la misma empresa") if customer && customer.company_id != company_id
    errors.add(:stop, "debe pertenecer a la misma empresa") if stop && stop.company_id != company_id
    errors.add(:stop, "debe pertenecer al cliente") if stop && customer && stop.customer_id != customer.id
    errors.add(:sync_operation, "debe pertenecer a la misma empresa") if sync_operation && sync_operation.company_id != company_id
    errors.add(:sync_operation, "debe corresponder a la visita") if sync_operation && stop && sync_operation.stop_id.present? && sync_operation.stop_id != stop.id
    errors.add(:actor, "debe pertenecer a la misma empresa") if actor && actor.company_id != company_id
  end
end
