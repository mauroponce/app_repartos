class WaterClosureCorrection < ApplicationRecord
  include TenantScoped

  belongs_to :stop
  belongs_to :actor, class_name: "User"
  belongs_to :sync_operation
  has_many :water_container_movements, dependent: :restrict_with_exception
  has_many :water_account_entries, dependent: :restrict_with_exception

  validate :same_company
  before_update :prevent_changes
  before_destroy :prevent_changes

  private

  def same_company
    if stop&.company_id != company_id || actor&.company_id != company_id || sync_operation&.company_id != company_id || sync_operation&.stop_id != stop_id
      errors.add(:base, "La corrección debe pertenecer a la empresa y a la visita")
    end
  end

  def prevent_changes
    errors.add(:base, "Las correcciones no se editan ni se borran")
    throw :abort
  end
end
