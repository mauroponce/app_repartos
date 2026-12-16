module TenantScoped
  extend ActiveSupport::Concern

  included do
    belongs_to :company
    before_validation :assign_current_company, on: :create

    scope :for_company, ->(company) { where(company_id: company.is_a?(Company) ? company.id : company) }
  end

  private

  def assign_current_company
    self.company ||= Current.company if Current.company.present?
  end
end
