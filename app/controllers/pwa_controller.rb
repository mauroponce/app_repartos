class PwaController < ApplicationController
  allow_unauthenticated_access only: %i[service_worker offline_shell]
  skip_forgery_protection only: :service_worker
  before_action :require_driver!, only: :manifest

  def manifest
    return head :not_found if params[:company_id].present? && params[:company_id].to_s != current_company.id.to_s

    brand = BrandIdentity.new(current_company)
    response.headers["Cache-Control"] = "private, no-store"
    icons = if brand.custom_logo?
      [ [ :icon_192, 192, "any" ], [ :icon_512, 512, "any" ],
        [ :maskable_192, 192, "maskable" ], [ :maskable_512, 512, "maskable" ] ].map do |size, pixels, purpose|
        { src: brand.logo_url(size), type: "image/png", sizes: "#{pixels}x#{pixels}", purpose: purpose }
      end
    else
      [ { src: "/icon.png", type: "image/png", sizes: "512x512", purpose: "any maskable" } ]
    end
    launch_url = driver_today_path(company_id: current_company.id)
    render json: { id: launch_url, name: brand.name, short_name: brand.short_name,
      description: "Ejecución de rutas y cierre de entregas sin conexión", start_url: launch_url,
      scope: "/repartidor/", display: "standalone", orientation: "portrait",
      background_color: "#f4f7fb", theme_color: "#245fd8", icons: icons },
      content_type: "application/manifest+json"
  end

  def service_worker
    response.headers["Service-Worker-Allowed"] = "/"
    files = Dir[Rails.root.join("app/javascript/**/*.js"), Rails.root.join("app/views/driver/today/*.erb"),
      Rails.root.join("app/views/layouts/driver.html.erb"), Rails.root.join("app/assets/**/*"),
      Rails.root.join("app/views/pwa/service_worker.js.erb"), Rails.root.join("app/views/shared/_icons_sprite.html.erb"),
      Rails.root.join("app/helpers/**/*.rb"), Rails.root.join("public/icon.png"),
      Rails.root.join("app/controllers/pwa_controller.rb"), Rails.root.join("config/importmap.rb"),
      Rails.root.join("config/routes.rb"), Rails.root.join("Gemfile.lock")].select { |file| File.file?(file) }.sort
    @shell_version = Digest::SHA256.hexdigest(files.map { |file| Digest::SHA256.file(file).hexdigest }.join)[0, 20]
    render template: "pwa/service_worker", formats: :js, content_type: "application/javascript"
  end

  def offline_shell
    @offline_shell = true
    @date = Date.new(2000, 1, 1)
    response.headers["Cache-Control"] = "public, max-age=0, must-revalidate"
    render template: "driver/today/show", layout: "driver"
  end

  private

  def current_company
    return super unless @offline_shell

    Struct.new(:id, :name, :business_type, :water_sizes) do
      def water_delivery? = true
    end.new(0, "", "water_delivery", [ 20, 12 ])
  end

  def current_user
    return super unless @offline_shell

    Struct.new(:id, :name).new(0, "")
  end
end
