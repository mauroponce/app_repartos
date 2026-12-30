class BrandIdentity
  MAX_SHORT_NAME = 16

  def initialize(company)
    @company = company
  end

  def name
    @company&.name.presence || "RutaHoy"
  end

  def short_name
    (@company.respond_to?(:driver_app_short_name) ? @company.driver_app_short_name : nil).presence || name.truncate(MAX_SHORT_NAME, omission: "…")
  end

  def title(section = nil)
    [ section.presence, name ].compact.join(" · ")
  end

  def custom_logo?
    @company.respond_to?(:logo) && @company.logo.attached?
  end

  def logo_url(size = :header)
    return "/icon.png" unless custom_logo?

    Rails.application.routes.url_helpers.brand_logo_path(company_id: @company.id, size: size, v: @company.logo.blob.key)
  end
end
