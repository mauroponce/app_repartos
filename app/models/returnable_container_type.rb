class ReturnableContainerType < ApplicationRecord
  belongs_to :company
  has_many :products, dependent: :restrict_with_error
  has_many :customer_container_balances, dependent: :restrict_with_error
  has_many :water_container_movements, dependent: :restrict_with_error
  has_many :stop_product_lines, dependent: :restrict_with_error

  normalizes :external_code, with: ->(code) { code.to_s.strip.presence }
  normalizes :name, with: ->(name) { name.to_s.strip.gsub(/\s+/, " ") }
  validates :external_code, uniqueness: { scope: :company_id }, allow_nil: true
  validates :name, presence: true, length: { maximum: 100 }
  validate :unique_name_for_company
  validates :historical_key, inclusion: { in: Product::HISTORICAL_KEYS }, uniqueness: { scope: :company_id }, allow_nil: true
  validate :historical_identity_unchanged, on: :update

  private

  def unique_name_for_company
    return if name.blank? || company_id.blank?
    normalized = name.downcase
    duplicates = self.class.where(company_id: company_id)
      .where("lower(regexp_replace(btrim(name), '[[:space:]]+', ' ', 'g')) = ?", normalized)
    duplicates = duplicates.where.not(id: id) if persisted?
    errors.add(:name, "ya existe en esta empresa") if duplicates.exists?
  end

  def historical_identity_unchanged
    return unless historical_key_in_database.present? && (will_save_change_to_historical_key? || will_save_change_to_company_id?)

    errors.add(:historical_key, "no se puede modificar")
  end
end
