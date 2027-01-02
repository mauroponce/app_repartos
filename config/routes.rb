Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  # PWA endpoints
  get "manifest" => "pwa#manifest", as: :pwa_manifest, defaults: { format: :json }
  get "brand/:company_id/logo/:size" => "brand_logos#show", as: :brand_logo
  get "service-worker" => "pwa#service_worker", as: :pwa_service_worker, defaults: { format: :js }
  get "repartidor/offline" => "pwa#offline_shell", as: :pwa_offline_shell

  # Autenticación (sin ruta pública de sign up)
  get "ingresar" => "sessions#new", as: :login
  resource :session, path: "sesion", only: %i[new create destroy], path_names: { new: "nueva" }
  resource :profile, path: "perfil", only: %i[edit update], path_names: { edit: "editar" }
  resource :impersonation, path: "suplantacion", only: %i[destroy]

  # Catálogo de localidades por provincia (select dinámico)
  get "localidades" => "localities#index", as: :localities, defaults: { format: :json }

  # Panel Super Admin (alta y gestión de empresas + admins iniciales)
  namespace :super_admin, path: "super-admin", path_names: { new: "nuevo", edit: "editar" } do
    resources :companies, path: "empresas", only: %i[index new create edit update] do
      resource :support, path: "soporte", only: %i[show update], controller: "support" do
        resources :contacts, only: %i[create update], controller: "support_contacts"
        resources :cases, only: %i[create show update], controller: "support_cases" do
          resources :events, only: %i[create], controller: "support_case_events"
        end
      end
      member do
        patch :toggle_active, path: "alternar-estado"
        post :impersonate, path: "ingresar-como"
        post :geocode_depot, path: "ubicar-deposito"
      end
      resources :admins, path: "administradores", only: %i[create update], controller: "company_admins"
      resources :water_import_locations, path: "ubicaciones-importadas", only: %i[show] do
        post :search, on: :member, path: "buscar"
        post :confirm, on: :member, path: "confirmar"
        post :confirm_manual, on: :member, path: "confirmar-mapa"
      end
      resources :water_workbook_v2_imports, path: "importar-distribuidora", only: %i[index new create show] do
        collection do
          get :template, path: "plantilla"
          get :instructions, path: "instrucciones"
          get :result, path: "resultado/:audit_id"
        end
        member do
          get :errors, path: "errores"
          post :review, path: "revisar"
          post :confirm, path: "confirmar"
        end
      end
    end
  end

  namespace :internal do
    namespace :support do
      get "search", to: "memory#search"
      get "companies/:company_id/context", to: "memory#context"
      get "companies/:company_id/cases", to: "memory#cases"
      patch "companies/:company_id/summary", to: "memory#summary"
      get "cases/:id", to: "memory#case_detail"
      patch "cases/:id", to: "memory#classify"
      post "cases", to: "memory#create_case"
      post "cases/:id/events", to: "memory#create_event"
      patch "cases/:id/status", to: "memory#status"
      get "solutions", to: "memory#solutions"
    end
  end

  # Panel Administración de Empresa (multi-tenant)
  namespace :admin, path: "admin", path_names: { new: "nuevo", edit: "editar" } do
    get "oportunidades", to: "commercial_opportunities#index", as: :commercial_opportunities
    patch "oportunidades/:id", to: "commercial_opportunities#update", as: :commercial_opportunity
    get "repartos", to: "planning#show", as: :planning
    resources :products, path: "productos", only: %i[index new create edit update destroy] do
      collection do
        get :prices, path: "precios"
        post :preview_prices, path: "precios/revisar"
        patch :update_prices, path: "precios"
      end
    end
    resources :sync_operations, path: "operaciones-repartidor", only: %i[index show] do
      patch :resolve, on: :member, path: "conciliar"
      patch :resolve_receipt, on: :member, path: "vincular-comprobante"
    end
    get "planificar", to: "planning#show"
    post "planificar/auto-planificar", to: "planning#auto_plan", as: :auto_plan
    get "recurrentes", to: redirect("/admin/clientes")

    get "repartos/tabla", to: "tracking#show", as: :tracking
    get "seguimiento", to: "tracking#show"
    get "rendiciones", to: "route_reconciliations#index", as: :route_reconciliations
    get "historial", to: "history#legacy", as: :history
    get "repartos/reportes", to: "history#index", as: :reports
    get "analizar/informe", to: "intelligent_reports#index", as: :intelligent_reports
    get "cuentas", to: "water_accounts#legacy_index", as: :water_accounts
    get "cuentas/exportar", to: "water_accounts#export_customers", as: :export_water_accounts
    get "cuentas/movimientos/exportar", to: "water_accounts#export_movements", as: :export_water_movements
    get "visitas-agua/exportar", to: "water_accounts#export_visits", as: :export_water_visits
    get "productos-agua/exportar", to: "water_accounts#export_products", as: :export_water_products
    get "cuentas/:customer_id", to: "water_accounts#legacy_show", as: :water_account
    post "cuentas/:customer_id/comprobantes-directos", to: "water_accounts#direct_upload_receipt", as: :water_account_receipt_uploads
    post "cuentas/:customer_id/pagos", to: "water_accounts#create_payment", as: :water_account_payments
    post "cuentas/:customer_id/ajustes", to: "water_accounts#create_adjustment", as: :water_account_adjustments
    get "cuentas/:customer_id/pagos/:payment_id/comprobante", to: "water_accounts#download_receipt", as: :water_account_payment_receipt
    post "cuentas/:customer_id/confirmar-apertura", to: "water_accounts#confirm_opening", as: :confirm_water_account_opening
    patch "transferencias/:id/revisar", to: "water_accounts#review_transfer", as: :review_water_transfer

    resources :incidents, path: "incidencias", only: %i[index new create show] do
      member do
        patch :take, path: "tomar"
        get :decision, path: "decision"
        patch :decide, path: "decidir"
        get :reschedule_form, path: "reprogramar"
        post :reschedule, path: "reprogramar"
      end
    end


    resources :delivery_routes, path: "rutas", only: %i[create update destroy] do
      member do
        post :optimize, path: "optimizar"
        patch :reassign, path: "reasignar"
        get :events, path: "historial-eventos"
        get :reconciliation, path: "rendicion", to: "route_reconciliations#show"
        post :confirm_reconciliation, path: "rendicion", to: "route_reconciliations#create"
        post :record_load, path: "carga", to: "route_load_movements#create"
      end
    end

    resources :stops, path: "paradas", only: %i[show new create edit update destroy] do
      collection do
        patch :bulk_assign, path: "asignar-lote"
        get :suggestions, path: "sugerencias"
        post :preview_past_resolutions, path: "resolver-pasadas/vista-previa", to: "stop_resolutions#preview"
        post :bulk_resolve_past, path: "resolver-pasadas", to: "stop_resolutions#bulk_create"
      end
      member do
        get :resolve_past, path: "resolver", to: "stop_resolutions#new"
        post :resolve_past, path: "resolver", to: "stop_resolutions#create"
        patch :assign, path: "asignar"
        patch :update_products, path: "productos"
        get :correction, path: "corregir"
        post :preview_correction, path: "corregir/vista-previa"
        patch :correct, path: "corregir"
        patch :move, path: "mover"
        patch :skip, path: "omitir"
        patch :restore, path: "restaurar"
      end
    end

    resources :customers, path: "clientes", only: %i[index new create edit update] do
      collection do
        get :suggestions, path: "sugerencias"
        post :geocode_lookup, path: "buscar-ubicacion"
        patch :assign_usual_driver, path: "asignar-repartidor"
      end
      member do
        patch :toggle_active
        get :history, path: "historial", to: "water_accounts#show"
        get :water_balance, path: "envases"
        patch :correct_water_balance, path: "envases/corregir"
      end
    end

    resources :customer_imports, path: "importaciones", only: %i[index new create show] do
      collection { get :template, path: "plantilla" }
      member do
        post :commit, path: "confirmar"
        patch :update_row, path: "actualizar-fila"
      end
    end

    resources :delivery_imports, path: "importaciones-entregas", only: %i[index new create show] do
      collection { get :template, path: "plantilla" }
      member do
        patch :update_row, path: "fila"
        post :commit, path: "confirmar"
      end
    end
    resources :deliveries, path: "entregas", only: %i[index] do
      collection do
        patch :bulk_assign, path: "asignar-lote"
        get :export, path: "exportar"
      end
    end

    resources :drivers, path: "repartidores", only: %i[index new create edit update] do
      member do
        patch :toggle_active, path: "alternar-estado"
      end
      resources :absences, path: "ausencias", only: %i[index create destroy], controller: "driver_absences" do
        collection do
          get :check_conflicts, path: "verificar-conflictos"
        end
      end
    end
  end

  # PWA Repartidores (offline-first)
  namespace :driver, path: "repartidor", path_names: { new: "nuevo", edit: "editar" } do
    get "hoy", to: "today#show", as: :today
    get "oportunidades", to: "opportunities#index", as: :opportunities
    get "sugerencias", to: "commercial_opportunities#index", as: :commercial_opportunities
    post "clientes/ubicacion", to: "customer_locations#create", as: :customer_location
    post "cargas-directas", to: "direct_uploads#create", as: :direct_uploads
    post "cobros/:operation_id/comprobante", to: "payment_receipts#create", as: :payment_receipt
    resources :sync_operations, path: "sincronizar", only: %i[create] do
      get :resolutions, on: :collection, path: "resoluciones"
    end
    resources :stops, path: "paradas", only: [] do
      resources :evidences, path: "evidencias", only: %i[create], controller: "stop_evidences"
    end
  end

  root "sessions#root"
end
