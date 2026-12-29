class Product < ApplicationRecord
  SALE_UNITS = %w[unit pack crate].freeze
  SALE_UNIT_LABELS = { "unit" => "Unidad", "pack" => "Pack", "crate" => "Cajón" }.freeze
  HISTORICAL_KEYS = %w[water_20l water_12l].freeze

  has_many :stop_product_lines, dependent: :restrict_with_error
  has_many :customer_products, dependent: :restrict_with_error

  scope :available, -> { where(active: true) }

  belongs_to :company
  belongs_to :returnable_container_type, optional: true

  normalizes :external_code, with: ->(code) { code.to_s.strip.presence }
  validates :external_code, uniqueness: { scope: :company_id }, allow_nil: true
  validates :name, presence: true, length: { maximum: 100 }
  validates :active, inclusion: { in: [ true, false ] }
  validates :sale_unit, inclusion: { in: SALE_UNITS }
  validates :price, presence: true, if: -> { historical_key.blank? }
  validates :price, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :containers_per_unit, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 2_147_483_647 }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :historical_key, inclusion: { in: HISTORICAL_KEYS }, uniqueness: { scope: :company_id }, allow_nil: true
  validate :container_belongs_to_company
  validate :historical_values_match_company
  validate :historical_identity_unchanged, on: :update
  before_destroy :prevent_destroy

  private

  def container_belongs_to_company
    return if returnable_container_type.nil? || returnable_container_type.company_id == company_id

    errors.add(:returnable_container_type, "debe pertenecer a la misma empresa")
  end

  def historical_values_match_company
    return if historical_key.blank? || company.nil? || !HISTORICAL_KEYS.include?(historical_key)

    size = historical_key.delete_prefix("water_")
    unless company.water_delivery? && price == company.public_send("water_price_#{size}") &&
        sale_unit == "unit" &&
        returnable_container_type&.historical_key == historical_key && containers_per_unit == 1
      errors.add(:base, "Los productos históricos se configuran desde la empresa")
    end
  end

  def historical_identity_unchanged
    return unless historical_key_in_database.present? && (will_save_change_to_historical_key? || will_save_change_to_company_id?)

    errors.add(:historical_key, "no se puede modificar")
  end

  def prevent_destroy
    errors.add(:base, "Los productos no se pueden eliminar")
    throw :abort
  end
end
