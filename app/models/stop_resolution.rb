class StopResolution < ApplicationRecord
  include TenantScoped

  belongs_to :original_stop, class_name: "Stop"
  belongs_to :target_stop, class_name: "Stop", optional: true
  belongs_to :resolved_by, class_name: "User"

  validates :kind, inclusion: { in: %w[rescheduled skipped] }
  validates :reason, presence: true, if: -> { kind == "skipped" }
  validate :same_company

  private

  def same_company
    errors.add(:base, "La resolución debe pertenecer a la misma empresa.") if
      [ original_stop, target_stop, resolved_by ].compact.any? { |record| record.company_id != company_id }
    errors.add(:base, "El destino debe ser posterior a la visita original.") if
      target_stop && original_stop && target_stop.scheduled_date <= original_stop.scheduled_date
  end
end
