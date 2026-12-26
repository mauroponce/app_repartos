class CommercialOpportunity < ApplicationRecord
  include TenantScoped

  KINDS = %w[replenishment lapsed decline former_product extra_quantity].freeze
  STATUSES = %w[pending contacted converted dismissed expired].freeze
  KIND_LABELS = {
    "replenishment" => "Reposición atrasada", "lapsed" => "Posible pérdida / recuperación",
    "decline" => "Menor consumo", "former_product" => "Producto discontinuado",
    "extra_quantity" => "Cantidad adicional"
  }.freeze

  belongs_to :customer
  belongs_to :product, optional: true
  belongs_to :source_stop, class_name: "Stop", optional: true
  belongs_to :result_stop, class_name: "Stop", optional: true
  belongs_to :handled_by, class_name: "User", optional: true

  validates :key, :source_signature, :explanation, :suggested_action, presence: true
  validates :key, uniqueness: { scope: :company_id }
  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validate :same_company

  scope :visible, -> { where(status: %w[pending contacted]) }

  def label
    KIND_LABELS.fetch(kind)
  end

  private

  def same_company
    [ customer, product, source_stop, result_stop, handled_by ].compact.each do |record|
      errors.add(:base, "La oportunidad debe pertenecer a la misma empresa") if record.company_id != company_id
    end
    errors.add(:source_stop, "debe corresponder al cliente") if source_stop && source_stop.customer_id != customer_id
    errors.add(:result_stop, "debe corresponder al cliente") if result_stop && result_stop.customer_id != customer_id
  end
end
