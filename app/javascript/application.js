// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"
import { installStyledSelects } from "lib/styled_select"
import { installStyledDateTimes } from "lib/styled_datetime"

installStyledSelects()
installStyledDateTimes()
