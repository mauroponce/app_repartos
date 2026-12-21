class ApplicationController < ActionController::Base
  include Authentication

  allow_browser versions: :modern
  around_action :set_locale_and_time_zone
  around_action :audit_support_transaction
  after_action :audit_support_mutation

  private

  def audit_support_transaction
    if session[:support_access_id].present? && !request.get? && !request.head?
      ActiveRecord::Base.transaction { yield }
    else
      yield
    end
  end

  def audit_support_mutation
    return unless Current.support_access && !request.get? && !request.head?
    return unless response.status.between?(200, 399)

    ids = params.permit(:id, :stop_id, :route_id, :company_id, :customer_id, :delivery_route_id).to_h
    Current.support_access.support_actions.create!(
      http_method: request.request_method,
      path: request.path,
      controller_action: "#{controller_name}##{action_name}",
      record_ids: ids,
      response_status: response.status
    )
  end

  def set_locale_and_time_zone(&block)
    I18n.with_locale(:es) do
      Time.use_zone(Company::BUENOS_AIRES_TIME_ZONE, &block)
    end
  end
end
