class PlatformProspectImport < ApplicationRecord
  belongs_to :platform_admin
  has_many :rows, class_name: "PlatformProspectImportRow", dependent: :destroy
  validates :state, inclusion: { in: %w[mapping review completed] }
end
