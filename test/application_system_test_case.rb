require "test_helper"

# Chrome puede informar un nodo de otro documento como UnknownError durante un render de Turbo.
# Normalizar sólo ese caso permite que Capybara vuelva a buscar el elemento y mantenga sus aserciones.
module ChromeDetachedDocumentNode
  def execute(...)
    super
  rescue Selenium::WebDriver::Error::UnknownError => error
    raise unless error.message.include?("Node with given id does not belong to the document")
    raise Selenium::WebDriver::Error::StaleElementReferenceError, error.message
  end
end
Selenium::WebDriver::Remote::Bridge.prepend(ChromeDetachedDocumentNode)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  # Los ejemplos de navegador comparten la conexión fijada de fixtures transaccionales.
  # Las carreras de negocio se prueban aparte con conexiones reales y sin esa transacción compartida.
  Capybara.server = :puma, { Threads: "0:1" }
  Capybara.default_max_wait_time = 45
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
    sessions.each_value do |session|
      session.server&.wait_for_pending_requests
      # El cuerpo Rack se cierra después del contador de Capybara; esta petición sin Rails actúa como barrera.
      if session.server && !session.server.responsive?
        raise "El servidor de pruebas no terminó las solicitudes."
      end
      session.raise_server_error!
    end
  ensure
    sessions&.clear
    super
  end

  def open_driver_visit(name)
    assert_selector "[data-driver-stop-groups]"
    if has_css?("[data-driver-detail-backdrop]:not([hidden])", wait: 0)
      return if find("[data-driver-detail-title]").text == name
      click_button "Volver"
    end
    unless has_css?("button.driver-stop", text: name, wait: 5)
      check "Ver realizadas"
    end
    page.document.synchronize do
      2.times do
        break if has_css?("[data-driver-detail-backdrop]:not([hidden])", wait: 0)
        find("button.driver-stop", text: name, match: :first, wait: 5).click
        break if has_css?("[data-driver-detail-backdrop]:not([hidden])", wait: 2)
      end
      assert_selector "[data-driver-detail-backdrop]:not([hidden])"
    end
    assert_selector "[data-driver-detail-title]", text: name
  end
end
