# Pin npm packages by running ./bin/importmap

pin "application"
pin "admin_v2_map"
pin "photon_places"
pin_all_from "app/javascript/offline", under: "offline"
pin "leaflet", to: "leaflet.js", preload: false
pin "route_map", to: "route_map.js"
pin "driver_route_map", to: "driver_route_map.js"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
