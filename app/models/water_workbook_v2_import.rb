class WaterWorkbookV2Import < ApplicationRecord
  include TenantScoped

  belongs_to :actor, class_name: "User"
  has_many :water_workbook_v2_openings, dependent: :restrict_with_error
  has_many :water_import_locations, dependent: :restrict_with_error

  validates :import_key, presence: true, uniqueness: { scope: :company_id }, length: { maximum: 255 }
  validates :content_digest, :review_digest, :reference_date, :confirmed_at, presence: true
  validates :contract_version, inclusion: { in: [ 2 ] }
  validate :authorized_actor_company
  before_update :prevent_changes
  before_destroy :prevent_changes

  private

  def authorized_actor_company
    return if actor.nil? || actor.super_admin? || actor.company_id == company_id

    errors.add(:actor, "debe pertenecer a la empresa o ser superadministrador")
  end

  def prevent_changes
    errors.add(:base, "La auditoría de importación no se puede modificar")
    throw :abort
  end
end
