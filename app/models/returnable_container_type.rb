class ReturnableContainerType < ApplicationRecord
  belongs_to :company
  has_many :products, dependent: :restrict_with_error
  has_many :customer_container_balances, dependent: :restrict_with_error
  has_many :water_container_movements, dependent: :restrict_with_error
  has_many :stop_product_lines, dependent: :restrict_with_error

  normalizes :external_code, with: ->(code) { code.to_s.strip.presence }
  validates :external_code, uniqueness: { scope: :company_id }, allow_nil: true
  validates :name, presence: true
  validates :historical_key, inclusion: { in: Product::HISTORICAL_KEYS }, uniqueness: { scope: :company_id }, allow_nil: true
  validate :historical_identity_unchanged, on: :update

  private

  def historical_identity_unchanged
    return unless historical_key_in_database.present? && (will_save_change_to_historical_key? || will_save_change_to_company_id?)

    errors.add(:historical_key, "no se puede modificar")
  end
end
