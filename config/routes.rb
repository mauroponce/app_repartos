Rails.application.routes.draw do
  namespace :platform, path: "plataforma" do
    resource :session, only: %i[new create destroy]
    resources :prospects, path: "prospectos" do
      resources :activities, only: :create, controller: "prospect_activities"
      member do
        patch :follow_up
        patch :link_company
        post :confirm_sale
        post :correct_price
        post :cancel_sale
        post :reactivate_sale
        post :reopen
      end
      collection do
        get :export
        get :export_allowed
      end
    end
    resources :prospect_imports, path: "importaciones-prospectos", only: %i[new create show update] do
      post :confirm, on: :member
    end
    get "agenda-comercial", to: "agenda#index", as: :agenda
    get "inicio", to: "dashboard#index", as: :dashboard
    resources :companies, path: "empresas", only: %i[index show new create]
    root to: "dashboard#index"
  end
  resource :session, only: [ :new, :create, :destroy ]
  get "acceso-repartidor", to: "driver_access#new", as: :new_driver_access
  post "acceso-repartidor", to: "driver_access#create", as: :driver_access_requests
  get "acceso-repartidor/:token", to: "driver_access#edit", as: :edit_driver_access
  patch "acceso-repartidor/:token", to: "driver_access#update", as: :driver_access
  get "up" => "rails/health#show", as: :rails_health_check
  get "/repartidor/manifest.webmanifest", to: "repartidor_pwa#manifest", as: :repartidor_manifest, defaults: { format: :json }
  get "/repartidor/service-worker.js", to: "repartidor_pwa#service_worker", as: :repartidor_service_worker
  get "/repartidor/shell", to: "repartidor_pwa#shell", as: :repartidor_shell
  get "/repartidor/api/v1/work", to: "driver_api/v1/sync#work"
  post "/repartidor/api/v1/operations", to: "driver_api/v1/sync#create"
  post "/repartidor/api/v1/evidences", to: "driver_api/v1/evidences#create"
  post "/repartidor/api/v1/location", to: "driver_api/v1/locations#create"
  get "/repartidor/api/v1/location", to: "driver_api/v1/locations#show"
  get "/repartidor/avisos", to: "driver_api/v1/workflows#inbox", as: :driver_workflow_inbox
  get "/repartidor/incidencias/:id", to: "driver_api/v1/workflows#incident", as: :driver_incident
  post "/repartidor/api/v1/workflow-operations", to: "driver_api/v1/workflows#create"
  resources :incident_photos, path: "fotos-incidencias", only: :show
  resources :delivery_evidences, path: "evidencias", only: :show
  resources :delivery_receipts, path: "comprobantes", only: :show
  get "/repartidor/api/v1/operations/:id", to: "driver_api/v1/sync#show"
  get "/repartidor", to: "repartidor#index", as: :repartidor_root
  get "/repartidor/hojas", to: "repartidor#scheduled", as: :repartidor_runs
  get "/repartidor/hojas/:id", to: "repartidor#upcoming", as: :repartidor_run
  patch "/repartidor/visitas/:id", to: "repartidor#update", as: :repartidor_visit
  scope "/admin" do
    post "ejemplos/:sample", to: "example_switch#switch", as: :admin_example_switch if Rails.env.development? || Rails.env.test?
    get "agenda-v2", to: "admin_overview#agenda", as: :admin_agenda
    get "asignaciones-v2", to: "admin_overview#assignments", as: :admin_assignments
    get "rutas-semanales-v2", to: "admin_overview#weekly_routes", as: :admin_weekly_routes
    get "hojas-de-ruta-v2", to: "admin_overview#sheets", as: :admin_sheets
    get "resumen-del-dia-v2", to: "admin_overview#daily_report", as: :admin_daily_report
    get "uso-de-flota-v2", to: "admin_overview#fleet_usage", as: :admin_fleet_usage
    resource :company_settings, path: "configuracion-empresa", only: [ :edit, :update ]
    resource :routing_settings, path: "configuracion-rutas", only: [ :edit, :update ]
    resources :incidents, path: "incidencias", only: [ :index, :new, :create, :show ] do
      post :act, on: :member, path: "acciones"
      post :publish_retry, on: :member, path: "publicar-reintento"
      get :retry_preview, on: :member, path: "prever-reintento"
    end
    resources :incident_causes, path: "causas", only: [ :index, :create, :update ] do
      post :move, on: :member
    end
    resources :workflow_tasks, path: "tareas", only: [ :index, :new, :create, :show, :update ]
    post "avisos/:id/leido", to: "workflow_tasks#read_notice", as: :read_internal_notice
    get "trabajo/buscar", to: "workflow_lookups#show", as: :workflow_lookup
    get "trabajo/contadores", to: "workflow_counts#show", as: :workflow_counts
    get "operaciones", to: "operations#show", as: :operations
    post "operaciones/cierre/reprogramar", to: "operations#reschedule_closure", as: :operations_reschedule_closure
    post "operaciones/transferir", to: "operations#bulk_transfer", as: :operations_bulk_transfer
    get "planificar-rutas", to: "daily_planning#show", as: :daily_planning
    get "planificar-rutas/clientes", to: "quick_stops#customers", as: :quick_stop_customers
    get "planificar-rutas/productos", to: "quick_stops#products", as: :quick_stop_products
    get "planificar-rutas/clientes-parecidos", to: "quick_stops#duplicates", as: :quick_stop_duplicates
    get "planificar-rutas/cliente-dia", to: "quick_stops#day", as: :quick_stop_day
    get "planificar-rutas/borradores", to: "quick_stops#drafts", as: :quick_stop_drafts
    post "planificar-rutas/agregar-parada", to: "quick_stops#create", as: :quick_stops
    post "planificar-rutas/preparar", to: "daily_planning#prepare", as: :daily_planning_prepare
    get "planificar-rutas/estado", to: "daily_planning#status", as: :daily_planning_status
    post "planificar-rutas/preparacion", to: "daily_planning#save_preparation", as: :daily_planning_save_preparation
    post "planificar-rutas/dividir", to: "daily_planning#split_preparation", as: :daily_planning_split_preparation
    patch "planificar-rutas/obligaciones/:order_id/paquetes", to: "daily_planning#update_packages", as: :daily_planning_update_packages
    patch "planificar-rutas/clientes/:customer_id/ubicacion", to: "daily_planning#locate", as: :daily_planning_locate
    get "planificar-rutas/seleccion", to: "daily_planning#selection_status", as: :daily_planning_selection_status
    post "planificar-rutas/asignar", to: "daily_planning#assign", as: :daily_planning_assign
    post "planificar-rutas/por-repartidor/optimizar", to: "daily_planning#optimize_driver", as: :daily_planning_optimize_driver
    post "planificar-rutas/transferir", to: "daily_planning#transfer", as: :daily_planning_transfer
    patch "planificar-rutas/hojas/:run_id", to: "daily_planning#update_run", as: :daily_planning_update_run
    post "planificar-rutas/hojas/:run_id/calcular", to: "daily_planning#calculate", as: :daily_planning_calculate
    post "planificar-rutas/hojas/:run_id/optimizar", to: "daily_planning#optimize", as: :daily_planning_optimize
    post "planificar-rutas/hojas/:run_id/publicar", to: "daily_planning#publish", as: :daily_planning_publish
    delete "planificar-rutas/hojas/:run_id/borrador", to: "daily_planning#remove_weekly_draft", as: :daily_planning_remove_weekly_draft
    post "planificar-rutas/hojas/:run_id/dejar-de-repetir", to: "daily_planning#stop_weekly_route", as: :daily_planning_stop_weekly_route
    post "planificar-rutas/obligaciones/:order_id/omitir", to: "daily_planning#omit_weekly_occurrence", as: :daily_planning_omit_weekly_occurrence
    delete "planificar-rutas/programaciones/:schedule_id/recuperar", to: "daily_planning#recover_weekly_occurrence", as: :daily_planning_recover_weekly_occurrence
    patch "planificar-rutas/hojas/:run_id/ordenar", to: "daily_planning#reorder", as: :daily_planning_reorder
    delete "planificar-rutas/hojas/:run_id/pedidos/:order_id", to: "daily_planning#remove", as: :daily_planning_remove
    get "operaciones/estado", to: "operations#snapshot", as: :operations_snapshot
    get "operaciones/mapa", to: "operations#map_data", as: :operations_map_data
    get "operaciones/entregas/:order_id/detalle", to: "operations#order_detail", as: :operations_order_detail
    post "operaciones/entregas/:order_id/despachar", to: "operations#change_assignment", as: :operations_dispatch
    post "operaciones/hojas/:run_id/repartidor", to: "operations#change_driver", as: :operations_change_driver
    post "operaciones/hojas/:run_id/vehiculo", to: "operations#change_vehicle", as: :operations_change_vehicle
    resources :driver_sync_operations, path: "sincronizaciones", only: [ :index, :show ]
    get "/", to: "operations#show", as: :admin_root
    resources :drivers, path: "repartidores", path_names: { new: "nuevo", edit: "editar" } do
      get :autocomplete, on: :collection, path: "sugerencias"
      post :link_profile, on: :member, path: "vincular-perfil"
    end
    resources :vehicles, path: "vehiculos", only: %i[index new create edit update], path_names: { new: "nuevo", edit: "editar" }
    resources :customers, path: "clientes", only: [ :index, :new, :create, :show, :edit, :update ], path_names: { new: "nuevo", edit: "editar" } do
      get :autocomplete, on: :collection, path: "sugerencias"
      get :order, on: :member, path: "pedido/nuevo"
    end
    resources :products, path: "productos", except: [ :destroy ], path_names: { new: "nuevo", edit: "editar" }
    resources :operation_imports, path: "importar-operacion", only: %i[index new create show] do
      get :template, on: :collection
      get :simple_template, on: :collection, path: "plantilla-entregas"
      get :errors, on: :member
      post :confirm, on: :member
      resources :groups, controller: "operation_import_groups", only: :update
      resources :rows, controller: "operation_import_rows", only: %i[edit update]
    end
    resources :product_imports, path: "importaciones-productos", only: [ :new, :create, :show, :update ] do
      get :template, on: :collection
      post :confirm, on: :member
    end
    resources :customer_imports, path: "importaciones-clientes", only: [ :new, :create, :show, :update ] do
      get :template, on: :collection
      get :errors, on: :member
      post :confirm, on: :member
      post :start, on: :member
      post :cancel, on: :member
      post :resume, on: :member
      resources :rows, controller: "customer_import_rows", only: [ :edit, :update ]
    end
    resources :customers, path: "clientes", only: [] do
      resources :delivery_schedules, path: "programaciones", only: [ :new, :create, :edit, :update ] do
        post :manage, on: :member, path: "estado"
        post :omit, on: :member, path: "omitir"
        get :generated, on: :member, path: "ocurrencias"
        patch :apply_generated, on: :member, path: "ocurrencias/aplicar"
      end
    end
    resources :delivery_orders, path: "entregas", except: :destroy, path_names: { new: "nueva", edit: "editar" } do
      post :generate, on: :collection, path: "generar"
      post :cancel, on: :member, path: "cancelar"
      post :reschedule, on: :member, path: "reprogramar"
    end
    resources :delivery_runs, path: "repartos", except: :destroy do
      get :load_plan, on: :member, path: "plan-carga"
      get :print_sheet, on: :member, path: "imprimir"
      get :multi, on: :collection, path: "varios-repartidores"
      post :create_optimized, on: :collection, path: "crear-optimizadas"
      get :available, on: :collection, path: "entregas-disponibles"
      post :add_orders, on: :member, path: "agregar-entregas"
      delete :remove_order, on: :member, path: "quitar-entrega/:order_id"
      patch :reorder, on: :member, path: "ordenar"
      resource :route_publication, controller: "route_publications", path: "confirmacion", only: [ :create, :show ] do
        post :manual, path: "publicar-manual"
      end
      resources :optimization_proposals, controller: "route_optimization_proposals", path: "optimizacion", only: [ :new, :create, :show, :destroy ] do
        post :apply, on: :member, path: "aplicar"
        post :publish, on: :member, path: "publicar"
      end
      resources :visits, path: "visitas", only: [ :new, :create, :edit, :update ]
    end
    resources :route_optimizations, path: "optimizaciones", only: :create
  end
  root to: "home#index"
end
