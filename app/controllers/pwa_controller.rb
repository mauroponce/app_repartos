class PwaController < ApplicationController
  allow_unauthenticated_access
  skip_forgery_protection only: :service_worker

  def manifest
    render template: "pwa/manifest", formats: :json, content_type: "application/manifest+json"
  end

  def service_worker
    response.headers["Service-Worker-Allowed"] = "/"
    files = Dir[Rails.root.join("app/javascript/**/*.js"), Rails.root.join("app/views/driver/today/*.erb"),
      Rails.root.join("app/views/layouts/driver.html.erb"), Rails.root.join("app/assets/**/*"),
      Rails.root.join("app/views/pwa/service_worker.js.erb"), Rails.root.join("app/views/shared/_icons_sprite.html.erb"),
      Rails.root.join("app/views/pwa/manifest.json.erb"), Rails.root.join("app/helpers/**/*.rb"), Rails.root.join("public/icon.png"),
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
