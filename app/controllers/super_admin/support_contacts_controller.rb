module SuperAdmin
  class SupportContactsController < BaseController
    before_action :set_company

    def create
      @company.transaction do
        contact = @company.company_contacts.create!(contact_params)
        audit(contact, "create", contact.attributes.slice("name", "role", "phone", "email", "user_id", "primary"))
      end
      redirect_to super_admin_company_support_path(@company), notice: "Contacto guardado."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to super_admin_company_support_path(@company), alert: e.record.errors.full_messages.to_sentence
    end

    def update
      @company.transaction do
        contact = @company.company_contacts.find(params[:id])
        contact.update!(contact_params)
        audit(contact, "update", contact.saved_changes.slice("name", "role", "phone", "email", "user_id", "primary")) if contact.saved_changes?
      end
      redirect_to super_admin_company_support_path(@company), notice: "Contacto actualizado."
    end

    private

    def set_company
      @company = Company.find(params[:company_id])
    end

    def contact_params
      params.require(:company_contact).permit(:name, :role, :phone, :email, :primary, :user_id)
    end

    def audit(contact, action, changes)
      @company.support_audit_entries.create!(actor: "admin", user: current_user, action: action,
        record_type: "CompanyContact", record_id: contact.id, changeset: changes)
    end
  end
end
