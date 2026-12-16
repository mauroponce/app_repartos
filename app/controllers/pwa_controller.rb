class PwaController < ApplicationController
  allow_unauthenticated_access
  skip_forgery_protection only: :service_worker

  def manifest
    render template: "pwa/manifest", formats: :json, content_type: "application/manifest+json"
  end

  def service_worker
    response.headers["Service-Worker-Allowed"] = "/"
    render template: "pwa/service_worker", formats: :js, content_type: "application/javascript"
  end
end
