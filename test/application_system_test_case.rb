require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  Capybara.default_max_wait_time = 20
  Selenium::WebDriver.logger.level = :warn

  if ENV["REMOTE_CHROME_URL"].present?
    Capybara.server_host = "0.0.0.0"
    Capybara.server_port = 9887
    Capybara.app_host = ENV.fetch("CAPYBARA_APP_HOST")
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1440, 900 ],
      options: { browser: :remote, url: ENV["REMOTE_CHROME_URL"] } do |options|
      options.add_argument "--no-sandbox"
      options.add_argument "--disable-dev-shm-usage"
      options.add_argument "--unsafely-treat-insecure-origin-as-secure=#{ENV.fetch('CAPYBARA_APP_HOST')}"
    end
  else
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1440, 900 ] do |options|
      options.binary = ENV["CHROME_BIN"] if ENV["CHROME_BIN"].present?
      options.add_argument "--no-sandbox"
      options.add_argument "--disable-dev-shm-usage"
      options.add_argument "--enable-unsafe-swiftshader"
      options.add_argument "--use-gl=angle"
      options.add_argument "--use-angle=swiftshader"
    end
  end

  def after_teardown
    sessions = Capybara.send(:session_pool)
    sessions.each_value { |session| session.driver.quit }
    sessions.clear
    super
  end
end
