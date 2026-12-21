require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  Capybara.default_max_wait_time = 10
  Selenium::WebDriver.logger.level = :warn

  driven_by :selenium, using: :headless_chrome, screen_size: [ 1440, 900 ] do |options|
    options.binary = ENV["CHROME_BIN"] if ENV["CHROME_BIN"].present?
    options.add_argument "--no-sandbox"
    options.add_argument "--disable-dev-shm-usage"
  end

  def after_teardown
    page.driver.quit
    super
  end
end
