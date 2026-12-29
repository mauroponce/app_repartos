class CompanyContact < ApplicationRecord
  belongs_to :company
  belongs_to :user, optional: true

  before_validation :normalize_contact
  validates :name, presence: true, length: { maximum: 120 }
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validate :user_belongs_to_company

  def self.normalize_phone(value)
    digits = value.to_s.gsub(/\D/, "")
    digits = digits.delete_prefix("00") if digits.start_with?("00")
    if digits.start_with?("549")
      digits
    elsif digits.start_with?("54")
      "549#{digits.delete_prefix('54').sub(/\A0/, '').sub(/\A(\d{2,4})15/, '\\1')}"
    elsif digits.start_with?("0")
      "549#{digits.delete_prefix('0').sub(/\A(\d{2,4})15/, '\\1')}"
    elsif digits.length == 10
      "549#{digits}"
    else
      digits
    end
  end

  private

  def normalize_contact
    self.email = email.to_s.strip.downcase.presence
    self.normalized_phone = self.class.normalize_phone(phone).presence
    self.user ||= company.users.find_by(email_address: email) if company && email.present?
  end

  def user_belongs_to_company
    errors.add(:user, "debe pertenecer a la empresa") if user && user.company_id != company_id
  end
end
