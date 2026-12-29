class CustomerContainerBalance < ApplicationRecord
  include TenantScoped

  attr_accessor :ledger_write

  belongs_to :customer
  belongs_to :returnable_container_type

  validates :returnable_container_type_id, uniqueness: { scope: [ :company_id, :customer_id ] }
  validates :quantity, numericality: { only_integer: true, greater_than_or_equal_to: -2_147_483_647, less_than_or_equal_to: 2_147_483_647 }
  validate :same_company
  validate :dynamic_changes_use_ledger
  validate :identity_unchanged, on: :update
  before_destroy :prevent_direct_destroy

  private

  def same_company
    if customer && returnable_container_type && (customer.company_id != company_id || returnable_container_type.company_id != company_id || !company&.water_delivery?)
      errors.add(:base, "El cliente y el envase deben pertenecer a la misma empresa de agua")
    end
  end

  def dynamic_changes_use_ledger
    return if ledger_write
    if new_record? || will_save_change_to_quantity? || will_save_change_to_opening_known? || will_save_change_to_needs_review? ||
        will_save_change_to_last_physical_count_movement_id? || will_save_change_to_historical_unverified?
      errors.add(:base, "El saldo debe modificarse mediante un movimiento de envases")
    end
  end

  def identity_unchanged
    if will_save_change_to_company_id? || will_save_change_to_customer_id? || will_save_change_to_returnable_container_type_id?
      errors.add(:base, "No se puede cambiar la identidad del saldo")
    end
  end

  def prevent_direct_destroy
    return if destroyed_by_association
    errors.add(:base, "El saldo no se puede eliminar")
    throw :abort
  end
end
