module SuperAdmin
  class CompanyAdminsController < BaseController
    def update
      company = Company.find(params[:company_id])
      admin = company.admins.find(params[:id])
      password = params.dig(:user, :password).to_s
      if password.length < 10
        redirect_to edit_super_admin_company_path(company), alert: "La nueva contraseña debe tener al menos 10 caracteres."
        return
      end
      admin.update!(password: password, password_confirmation: password)
      admin.sessions.delete_all
      redirect_to edit_super_admin_company_path(company), notice: "Clave renovada. Entregala por un canal privado."
    end

    def create
      @company = Company.find(params[:company_id])
      pwd = params.dig(:user, :password).to_s
      if pwd.length < 10
        redirect_to edit_super_admin_company_path(@company), alert: "La contraseña debe tener al menos 10 caracteres."
        return
      end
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
          notice: "Administrador creado: #{admin.email_address}. Entregá la clave por un canal privado."
      else
        redirect_to edit_super_admin_company_path(@company),
          alert: admin.errors.full_messages.to_sentence
      end
    end
  end
end
