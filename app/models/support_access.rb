class SupportAccess < ApplicationRecord
  belongs_to :company
  belongs_to :super_admin, class_name: "User"
  belongs_to :represented_user, class_name: "User"
  has_many :support_actions, dependent: :restrict_with_error

  validates :reason, presence: true, length: { maximum: 300 }
  validate :participants_match_access

  private

  def participants_match_access
    errors.add(:super_admin, "debe ser un superadministrador") unless super_admin&.super_admin?
    errors.add(:represented_user, "debe ser administrador de la empresa") unless represented_user&.admin? && represented_user.company_id == company_id
  end
end
