require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  Capybara.default_max_wait_time = 20
  Selenium::WebDriver.logger.level = :warn

  driven_by :selenium, using: :headless_chrome, screen_size: [ 1440, 900 ] do |options|
    options.binary = ENV["CHROME_BIN"] if ENV["CHROME_BIN"].present?
    options.add_argument "--no-sandbox"
    options.add_argument "--disable-dev-shm-usage"
    options.add_argument "--enable-unsafe-swiftshader"
    options.add_argument "--use-gl=angle"
    options.add_argument "--use-angle=swiftshader"
  end

  def after_teardown
    sessions = Capybara.send(:session_pool)
    sessions.each_value { |session| session.driver.quit }
    sessions.clear
    super
  end
end
