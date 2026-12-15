// The operational lists must still boot when the map library is unavailable.
// Load Stimulus after Leaflet settles so controllers see a stable map state.
import("leaflet")
  .then(module => { window.L = module })
  .catch(() => { window.L = null })
  .finally(() => import("application"))
