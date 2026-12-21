require "test_helper"

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1440, 900 ] do |options|
    options.add_argument "--no-sandbox"
    options.add_argument "--disable-dev-shm-usage"
  end

  def after_teardown
    page.driver.quit
    super
  end
end
