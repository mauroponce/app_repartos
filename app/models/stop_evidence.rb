class StopEvidence < ApplicationRecord
  include TenantScoped

  KINDS = %w[photo signature attachment].freeze
  ALLOWED_CONTENT_TYPES = %w[image/jpeg image/png image/webp application/pdf].freeze
  MAX_FILE_SIZE = 10.megabytes

  belongs_to :stop
  belongs_to :uploaded_by, class_name: "User"
  has_one_attached :file

  validates :operation_id, :evidence_uuid, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :evidence_uuid, uniqueness: { scope: :company_id }
  validate :file_presence_and_constraints
  validate :validate_tenant_associations

  private

  def file_presence_and_constraints
    unless file.attached?
      errors.add(:file, "debe adjuntarse un archivo")
      return
    end

    blob = file.blob
    return unless blob

    unless ALLOWED_CONTENT_TYPES.include?(blob.content_type)
      errors.add(:file, "debe ser una imagen JPEG, PNG, WebP o un PDF")
    end

    if blob.byte_size > MAX_FILE_SIZE
      errors.add(:file, "no puede superar los 10 MB")
    end
  end

  def validate_tenant_associations
    if stop.present? && stop.company_id != company_id
      errors.add(:stop, "debe pertenecer a la misma empresa")
    end
    if uploaded_by.present? && uploaded_by.company_id != company_id
      errors.add(:uploaded_by, "debe pertenecer a la misma empresa")
    end
  end
end
