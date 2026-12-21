class DeliveryImport < ApplicationRecord
  include TenantScoped

  belongs_to :uploaded_by, class_name: "User"
  has_many :rows, class_name: "DeliveryImportRow", dependent: :destroy

  validates :status, inclusion: { in: %w[review committed] }
  validate :uploader_belongs_to_company

  private

  def uploader_belongs_to_company
    errors.add(:uploaded_by, "debe pertenecer a la misma empresa") if uploaded_by && uploaded_by.company_id != company_id
  end
end
