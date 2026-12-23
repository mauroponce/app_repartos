class WaterWorkbookV2Opening < ApplicationRecord
  include TenantScoped

  belongs_to :customer
  belongs_to :water_workbook_v2_import
  belongs_to :returnable_container_type, optional: true

  validates :kind, inclusion: { in: %w[account container] }
  validate :same_company
  before_update :prevent_changes
  before_destroy :prevent_changes

  private

  def same_company
    if customer&.company_id != company_id || water_workbook_v2_import&.company_id != company_id ||
        (returnable_container_type && returnable_container_type.company_id != company_id)
      errors.add(:base, "La apertura debe pertenecer a la misma empresa")
    end
  end

  def prevent_changes
    errors.add(:base, "La evidencia de apertura no se puede modificar")
    throw :abort
  end
end
