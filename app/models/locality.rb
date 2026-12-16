class Locality < ApplicationRecord
  # Área Metropolitana: una empresa de CABA o Buenos Aires puede tener clientes en ambas jurisdicciones.
  AMBA_PROVINCES = [ "Ciudad Autónoma de Buenos Aires", "Buenos Aires" ].freeze

  has_many :customers, dependent: :restrict_with_error
  has_many :companies, foreign_key: :depot_locality_id, dependent: :nullify

  before_validation :compute_normalized_name

  validates :province_code, :province_name, :name, :normalized_name, presence: true
  validates :georef_id, uniqueness: true, allow_nil: true

  scope :for_province, ->(province_name) { where(province_name: province_name).order(:name, :department_name) }
  scope :provinces_list, -> { distinct.order(:province_name).pluck(:province_name) }

  def self.normalize_text(text)
    I18n.transliterate(text.to_s).downcase.gsub(/[^a-z0-9\s]/, " ").squish
  end

  # Coincidencia estricta por nombre normalizado. Devuelve nil si no hay match
  # o si el nombre es ambiguo dentro de las provincias indicadas.
  def self.find_in_province(province_names, raw_name)
    normalized = normalize_text(raw_name)
    return nil if normalized.blank?

    matches = where(province_name: province_names, normalized_name: normalized).limit(2).to_a
    matches.one? ? matches.first : nil
  end

  # Recalcula qué nombres se repiten dentro de una misma provincia.
  def self.refresh_ambiguity!
    duplicated = select(:province_name, :normalized_name).group(:province_name, :normalized_name).having("COUNT(*) > 1")
    transaction do
      update_all(name_ambiguous: false)
      where("(province_name, normalized_name) IN (#{duplicated.to_sql})").update_all(name_ambiguous: true)
    end
  end

  # Nombre para selects: agrega el partido/departamento solo cuando hace falta desambiguar.
  def label
    name_ambiguous? && department_name.present? ? "#{name} (#{department_name})" : name
  end

  def coordinates
    return nil unless latitude.present? && longitude.present?
    [ latitude.to_f, longitude.to_f ]
  end

  private

  def compute_normalized_name
    self.normalized_name = self.class.normalize_text(name) if name.present?
  end
end
