module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :require_authentication
    helper_method :authenticated?, :current_user, :current_company, :impersonating?
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :require_authentication, **options
    end
  end

  private

  def authenticated?
    resume_session.present?
  end

  def current_user
    Current.user
  end

  def current_company
    Current.company
  end

  def require_authentication
    resume_session || request_authentication
  end

  def resume_session
    Current.session ||= find_session_by_cookie
  end

  def find_session_by_cookie
    return nil unless cookies.signed[:session_id]

    session = Session.includes(user: :company).find_by(id: cookies.signed[:session_id])
    return nil if session && session.created_at < 30.days.ago
    return nil unless session&.user&.active?
    return nil if !session.user.super_admin? && !session.user.company&.active?

    if session && self.session[:support_access_id]
      access = SupportAccess.find_by(id: self.session[:support_access_id], represented_user_id: session.user_id, ended_at: nil)
      if access && !access.company.support_allowed_until&.future?
        access.update!(ended_at: Time.current)
        return nil
      end
      return nil unless access
      Current.support_access = access
    end
    session
  end

  def request_authentication
    session[:return_to_after_authenticating] = request.url if request.get? && request.format.html?
    respond_to do |format|
      format.html { redirect_to login_path }
      format.json { render json: { error: "No autenticado" }, status: :unauthorized }
    end
  end

  def start_new_session_for(user)
    user.sessions.create!(user_agent: request.user_agent, ip_address: request.remote_ip).tap do |new_session|
      Current.session = new_session
      cookies.signed[:session_id] = {
        value: new_session.id,
        expires: 30.days.from_now,
        httponly: true,
        secure: Rails.env.production?,
        same_site: :lax
      }
    end
  end

  def terminate_session
    Current.support_access&.update!(ended_at: Time.current)
    Current.support_access = nil
    Current.session&.destroy
    Current.session = nil
    cookies.delete(:session_id)
    session.delete(:impersonator_session_id)
    session.delete(:support_access_id)
  end

  def impersonating?
    impersonator_session.present?
  end

  def impersonate_user!(user, access:)
    session[:impersonator_session_id] = Current.session.id
    session[:support_access_id] = access.id
    Current.support_access = access
    start_new_session_for(user)
  end

  def stop_impersonating!
    original_session = impersonator_session
    return false unless original_session

    Current.session&.destroy
    Current.support_access&.update!(ended_at: Time.current)
    Current.support_access = nil
    Current.session = original_session
    cookies.signed[:session_id] = {
      value: original_session.id,
      expires: 30.days.from_now,
      httponly: true,
      secure: Rails.env.production?,
      same_site: :lax
    }
    session.delete(:impersonator_session_id)
    session.delete(:support_access_id)
    true
  end

  def impersonator_session
    return nil unless session[:impersonator_session_id]

    @impersonator_session ||= Session.includes(:user).find_by(id: session[:impersonator_session_id]).then do |s|
      s if s&.user&.super_admin? && s.user.active?
    end
  end

  def home_path_for(user)
    return login_path unless user

    case user.role
    when "super_admin" then super_admin_companies_path
    when "admin" then admin_planning_path
    when "driver" then driver_today_path
    else login_path
    end
  end

  def require_super_admin!
    redirect_to home_path_for(current_user), alert: "Acceso restringido." unless current_user&.super_admin?
  end

  def require_admin!
    unless current_user&.admin? && current_company.present?
      redirect_to home_path_for(current_user), alert: "Acceso exclusivo para administradores de empresa."
    end
  end

  def require_driver!
    unless current_user&.driver? && current_company.present?
      respond_to do |format|
        format.html { redirect_to home_path_for(current_user), alert: "Acceso exclusivo para repartidores." }
        format.json { render json: { error: "Acceso denegado" }, status: :forbidden }
      end
    end
  end
end
