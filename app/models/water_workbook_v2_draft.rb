class WaterWorkbookV2Draft < ApplicationRecord
  belongs_to :company
  belongs_to :actor, class_name: "User"
  belongs_to :water_workbook_v2_import, optional: true
  has_one_attached :source_file

  validates :import_key, :file_digest, :reference_date, :expires_at, presence: true
  validates :status, inclusion: { in: %w[review completed] }

  def expired?
    expires_at <= Time.current
  end
end
