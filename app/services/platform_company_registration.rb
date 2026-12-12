class PlatformCompanyRegistration
  class InvalidRegistration < StandardError; end
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :name, :string
  attribute :province, :string, default: "Buenos Aires"
  attribute :time_zone, :string, default: "America/Argentina/Buenos_Aires"
  attribute :administrator_name, :string
  attribute :administrator_email, :string
  attribute :password, :string
  attr_reader :company

  validates :name, :province, :time_zone, :administrator_name, :administrator_email, presence: true
  validates :administrator_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :password, presence: true, length: { minimum: 12 }, format: { with: /\A(?=.*[a-zA-Z])(?=.*\d).+\z/, message: "debe incluir letras y números" }

  def save
    return false unless valid?
    save!
    true
  rescue ActiveRecord::RecordInvalid => error
    error.record.errors.full_messages.each { |message| errors.add(:base, message) }
    false
  rescue ActiveRecord::RecordNotUnique
    errors.add(:base, "El email del administrador ya está registrado.")
    false
  end

  def save!
    raise InvalidRegistration, errors.full_messages.to_sentence unless valid?
    Company.transaction do
      @company = Company.create!(attributes.slice("name", "province", "time_zone"))
      administrator = @company.users.create!(name: administrator_name, email_address: administrator_email,
        password: password, role: :administrator, status: :active)
      @company.update!(primary_administrator: administrator)
    end
    @company
  end
end
