class PlatformProspectImportRow < ApplicationRecord
  belongs_to :platform_prospect_import
  belongs_to :platform_prospect, optional: true
  validates :number, numericality: { only_integer: true, greater_than: 0 }
  validates :state, inclusion: { in: %w[pending new existing ambiguous error created] }
end
