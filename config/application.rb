require_relative "boot"
require "uri"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Rutahoy
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Un nombre explícito de test tiene prioridad sobre la URL heredada de .env.
    # Si esa URL apunta a otra base, usar la base de test local reutilizable.
    config.before_initialize do
      if Rails.env.test?
        test_url_name = URI.parse(ENV["DATABASE_URL"]).path.delete_prefix("/") if ENV["DATABASE_URL"].present?
        ENV.delete("DATABASE_URL") if ENV["RUTAHOY_TEST_DATABASE"].present? || !test_url_name.to_s.match?(/\Arutahoy_test(?:_[a-z0-9_]+)?\z/)
      end
      ENV.delete("DATABASE_URL") if ENV["DB_HOST"].present? && !Rails.env.test?
    end

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    config.time_zone = "America/Argentina/Buenos_Aires"
    config.i18n.default_locale = :es
    config.i18n.available_locales = [ :es, :en ]
    config.i18n.fallbacks = [ :es, :en ]
  end
end
