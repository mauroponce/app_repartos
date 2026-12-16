module SuperAdmin
  class CompanyAdminsController < BaseController
    def create
      @company = Company.find(params[:company_id])
      pwd = params.dig(:user, :password).presence || SecureRandom.base58(14)
      admin = @company.users.build(
        name: params.dig(:user, :name),
        email_address: params.dig(:user, :email_address),
        password: pwd,
        password_confirmation: pwd,
        role: "admin",
        active: true
      )

      if admin.save
        redirect_to edit_super_admin_company_path(@company),
          notice: "Administrador creado: #{admin.email_address} · Clave: #{pwd}"
      else
        redirect_to edit_super_admin_company_path(@company),
          alert: admin.errors.full_messages.to_sentence
      end
    end
  end
end
