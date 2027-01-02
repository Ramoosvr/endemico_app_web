Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  get  "login"  => "sessions#new",     as: :login
  post "login"  => "sessions#create"
  delete "logout" => "sessions#destroy", as: :logout

  get    "backoffice" => "backoffice#index", as: :backoffice

  get    "usuarios"          => "users#index",   as: :usuarios
  post   "usuarios"          => "users#create"
  get    "usuarios/:id/edit" => "users#edit",    as: :edit_usuario
  patch  "usuarios/:id"      => "users#update",  as: :usuario
  delete "usuarios/:id"      => "users#destroy"

  get "main" => "main#index", as: :main
  get "baristas" => "main#baristas", as: :baristas
  post "baristas/elegir" => "main#choose_barista", as: :choose_barista

  get "catalogo/:kind" => "catalogo#show", as: :catalogo, constraints: { kind: /bebida|comida|postre/ }

  get "pedido" => "pedidos#index", as: :pedido

  get  "corte" => "cortes#index", as: :corte
  post "corte/upload" => "cortes#upload_to_drive", as: :corte_upload

  get  "pendientes"            => "pendientes#index",            as: :pendientes
  post "pendientes/:id/listo"  => "pendientes#mark_prepared",    as: :pendiente_listo
  post "pendientes/todos"      => "pendientes#mark_all_prepared", as: :pendientes_todos
  post "pendientes/:id/pago"   => "pendientes#update_payment",    as: :pendiente_pago

  # Cuentas abiertas de los clientes en mesa (se ven en Pendientes).
  post   "cuentas/salir"              => "tabs#leave",       as: :leave_tab
  post   "cuentas/:id/abrir"          => "tabs#enter",       as: :enter_tab
  post   "cuentas/:id/barra"          => "tabs#send_to_bar", as: :tab_send_to_bar
  post   "cuentas/:id/cerrar"         => "tabs#close",       as: :close_tab
  delete "cuentas/:id/items/:item_id" => "tabs#remove_item", as: :tab_item

  get  "pedidos-app"              => "app_orders#index",   as: :app_orders
  get  "pedidos-app/estado"       => "app_orders#poll",    as: :app_orders_poll
  post "pedidos-app/:id/avanzar"  => "app_orders#advance", as: :app_order_advance
  post "pedidos-app/:id/devolver" => "app_orders#refund",  as: :app_order_refund
  post "pedidos-app/:id/cambio"   => "app_orders#offer_swap", as: :app_order_offer_swap
  post "pedidos-app/abrir"        => "app_orders#store",   as: :app_orders_store
  get  "promo-app"                => "app_promos#show",    as: :app_promo

  # Procesos: checklists de cafetería por turno; compras y almacén aún por definir.
  checklists = /abrir_manana|cerrar_manana|abrir_tarde|cerrar_tarde/
  get   "procesos/cafeteria(/:checklist)"           => "procesos#cafeteria", as: :procesos_cafeteria, constraints: { checklist: checklists }
  post  "procesos/cafeteria/:checklist/responsable" => "procesos#set_lead",  as: :procesos_responsable, constraints: { checklist: checklists }
  post  "procesos/tareas/:id/hecho"                 => "procesos#toggle",    as: :proceso_hecho
  post  "procesos/tareas/:id/foto"                 => "procesos#photo",     as: :proceso_foto
  patch "procesos/tareas/:id/nota"                  => "procesos#note",      as: :proceso_nota
  # Proceso de compras = Llegó mercancía (Diego, 13 dic).
  get   "procesos/compras" => redirect("/entradas"), as: :procesos_compras
  get   "procesos/almacen"                => "almacen#index",       as: :procesos_almacen
  get   "procesos/almacen"                => "almacen#index",       as: :almacen
  get   "procesos/almacen/quien"          => "almacen#quien",       as: :almacen_quien
  post  "procesos/almacen/quien"          => "almacen#set_quien"
  get   "procesos/almacen/contar(/:familia)" => "almacen#contar",   as: :almacen_contar
  patch "procesos/almacen/contar/:ingredient_id" => "almacen#save_line", as: :almacen_linea
  get   "procesos/almacen/revisar"        => "almacen#revisar",     as: :almacen_revisar
  patch "procesos/almacen/revisar/:id"    => "almacen#motivo",      as: :almacen_motivo
  post  "procesos/almacen/cerrar"         => "almacen#cerrar",      as: :almacen_cerrar
  get   "procesos/almacen/lista"          => "almacen#lista",       as: :almacen_lista
  patch "procesos/almacen/lista/:id"      => "almacen#update_item", as: :almacen_item
  post  "procesos/almacen/caducidad/:id"  => "almacen#caducidad",   as: :almacen_caducidad
  get   "procesos/almacen/historial"      => "almacen#historial",   as: :almacen_historial
  get   "procesos/almacen/historial/:id"  => "almacen#detalle",     as: :almacen_detalle
  get   "procesos/historial" => "procesos#historial", as: :procesos_historial
  get   "protocolo/:tipo" => "protocolos#show", as: :protocolo, constraints: { tipo: /atencion|ventas/ }
  get   "procesos/checador"        => "checador#show",    as: :checador
  get   "procesos/checador/estado" => "checador#poll",    as: :checador_poll
  get   "procesos/asistencia"      => "asistencia#index", as: :asistencia
  # Celular de la barista (sin sesión): checar con Face ID y dar de alta su Face ID.
  get   "checar"                => "checadas#show",           as: :checar
  post  "checar/opciones"       => "checadas#punch_options",  as: :checar_opciones
  post  "checar"                => "checadas#punch"
  get   "alta-faceid"           => "checadas#enroll",         as: :alta_faceid
  post  "alta-faceid/opciones"  => "checadas#enroll_options", as: :alta_faceid_opciones
  post  "alta-faceid"           => "checadas#enroll_create"
  get    "ajustes/baristas/:id/faceid"                => "barista_passkeys#show",    as: :barista_faceid
  delete "ajustes/baristas/:id/faceid/:passkey_id"    => "barista_passkeys#destroy", as: :barista_faceid_quitar
  get   "procesos/editar"            => "process_tasks#index",  as: :procesos_tareas
  post  "procesos/editar"            => "process_tasks#create"
  patch "procesos/editar/:id"        => "process_tasks#update", as: :procesos_tarea
  post  "procesos/editar/:id/mover"  => "process_tasks#move",   as: :procesos_tarea_mover
  post  "procesos/editar/:id/quitar" => "process_tasks#toggle", as: :procesos_tarea_quitar

  get  "pruebas"         => "pruebas#index",   as: :pruebas
  post "pruebas/consume" => "pruebas#consume", as: :pruebas_consume
  get  "pruebas/nueva-bebida"            => "drink_tests#new",    as: :nueva_bebida
  post "pruebas/nueva-bebida"            => "drink_tests#create"
  post "pruebas/nueva-bebida/:id/anular" => "drink_tests#annul",  as: :anular_nueva_bebida

  get  "ventas"       => "ventas#index",   as: :ventas
  get  "devoluciones" => "refunds#index",  as: :devoluciones
  post "devoluciones" => "refunds#create"

  get  "merma" => "mermas#index",  as: :merma
  post "merma" => "mermas#create"
  post "merma/:id/clasificar" => "mermas#verdict", as: :clasificar_merma
  post "merma/preparados" => "mermas#preparados", as: :merma_preparados
  post "merma/devoluciones" => "supplier_returns#create", as: :devoluciones_proveedor
  post "merma/devoluciones/:id/resolver" => "supplier_returns#resolve", as: :resolver_devolucion_proveedor
  post "merma/devoluciones/:id/anular" => "supplier_returns#annul", as: :anular_devolucion_proveedor

  get  "entradas"             => "entradas#index",  as: :entradas
  get  "entradas/diferencias" => "entradas#diferencias", as: :diferencias_entradas
  get  "entradas/tickets"     => "entradas#tickets",     as: :tickets_entradas
  post "entradas/:id/precio"   => "entradas#conciliar_precio", as: :conciliar_precio_entrada
  post "entradas/insumo-nuevo" => "entradas#insumo_nuevo", as: :insumo_nuevo_entradas
  post "entradas/ticket/:id/anular" => "entradas#anular_ticket", as: :anular_ticket_entrada
  post "entradas"             => "entradas#create"
  post "entradas/:id/anular"  => "entradas#anular", as: :anular_entrada

  post "retiro-caja" => "cash_withdrawals#create", as: :cash_withdrawal
  post "retiros/:id/anular" => "cash_withdrawals#anular", as: :anular_retiro
  post "agregar-caja" => "cash_deposits#create", as: :cash_deposit
  post "depositos-caja/:id/anular" => "cash_deposits#anular", as: :anular_deposito
  get  "efectivo"        => "efectivo#index",  as: :efectivo
  post "efectivo/retiro" => "efectivo#retiro", as: :efectivo_retiro

  get  "preparacion"            => "producciones#index",  as: :produccion
  post "preparacion"            => "producciones#create"
  post "preparacion/:id/anular" => "producciones#anular", as: :anular_produccion
  get  "produccion", to: redirect("/preparacion")
  get  "proveedores" => "supplier_payments#index", as: :proveedores
  # A quién le debemos: lo que llegó con pago pendiente (admin y gerente).
  get  "consigna/:supplier" => "consignment_cuts#new", as: :consignment_cut
  post "consigna/:supplier" => "consignment_cuts#create"
  get  "deudas" => "deudas#index", as: :deudas
  post "deudas/saldo" => "deudas#saldo", as: :saldo_deudas
  post "proveedores" => "supplier_payments#create"
  get  "proveedores/:id/ligar" => "supplier_payments#ligar", as: :ligar_pago
  post "proveedores/:id/ligar" => "supplier_payments#relink"
  patch "proveedores/:id" => "supplier_payments#update", as: :proveedor_pago
  post "proveedores/:id/anular" => "supplier_payments#annul", as: :anular_pago
  post "proveedores/:id/devolucion" => "supplier_payments#refund", as: :devolucion_pago
  post "proveedores/devoluciones/:refund_id/anular" => "supplier_payments#annul_refund", as: :anular_devolucion

  get  "caja"        => "cash_counts#index",  as: :cash_counts
  # Antes de caja/:id. Corte con stock que no cuadra: pedir y resolver autorización.
  get  "caja/autorizaciones"               => "stock_authorizations#index",     as: :stock_authorizations
  post "caja/autorizaciones"               => "stock_authorizations#create"
  post "caja/autorizaciones/:id/autorizar" => "stock_authorizations#authorize", as: :authorize_stock_authorization
  post "caja/autorizaciones/:id/rechazar"  => "stock_authorizations#reject",    as: :reject_stock_authorization
  get  "caja/nueva"  => "cash_counts#new",    as: :new_cash_count
  post "caja/dinero"               => "money_authorizations#create",    as: :money_authorizations
  post "caja/dinero/:id/autorizar" => "money_authorizations#authorize", as: :authorize_money_authorization
  post "caja/dinero/:id/rechazar"  => "money_authorizations#reject",    as: :reject_money_authorization
  get  "caja/:id"    => "cash_counts#show",   as: :cash_count
  post "caja/:id/anular" => "cash_counts#annul", as: :annul_cash_count
  post "caja"        => "cash_counts#create"

  get "google_oauth/authorize" => "google_oauth#authorize", as: :google_oauth_authorize
  get "google_oauth/callback"  => "google_oauth#callback",  as: :google_oauth_callback
  delete "google_oauth"        => "google_oauth#destroy",   as: :google_oauth_disconnect

  get "stock" => "products#index", as: :stock
  resources :products, except: [ :index, :new ] do
    patch :en_main, on: :member
    resources :product_ingredients, only: [ :create, :update, :destroy ]
    resources :option_groups, only: [ :create, :update, :destroy ] do
      post :agregar_insumo, on: :member
    end
  end

  get "insumos" => "ingredients#index", as: :insumos
  get "insumos/lotes" => "lotes#index", as: :lotes
  resources :ingredients, only: [ :index, :create, :edit, :update, :destroy ] do
    post :compra, on: :member
    post :reactivar, on: :member
    collection do
      get  :recetas
      post :actualizar_recetas
      get  :movimientos
    end
  end

  get   "ajustes" => "settings#index", as: :ajustes
  patch "ajustes" => "settings#update"
  post  "ajustes/baristas" => "barista_names#create", as: :ajustes_baristas
  patch "ajustes/baristas/:id/activa" => "barista_names#toggle", as: :ajustes_barista_toggle
  patch "ajustes/baristas/:id/slack" => "barista_names#slack", as: :ajustes_barista_slack
  patch "ajustes/baristas/:id/descanso/:wday" => "barista_names#rest_day", as: :ajustes_barista_descanso
  post  "ajustes/slack-prueba" => "settings#slack_test", as: :ajustes_slack_test
  post  "ajustes/reporte-diario-prueba" => "settings#daily_report_test", as: :ajustes_daily_report_test

  resources :api_tokens, only: [ :index, :create, :destroy ], path: "api-tokens"

  get "reportes" => "reportes#index", as: :reportes

  get  "facturacion"            => "facturacion#index",  as: :facturacion
  post "facturacion/:id/toggle" => "facturacion#toggle", as: :facturacion_toggle
  post   "facturacion/:id/foto" => "facturacion#foto",        as: :facturacion_foto
  delete "facturacion/:id/foto" => "facturacion#quitar_foto"
  get "ganancias" => "ganancias#index", as: :ganancias
  get "ingresos-y-egresos" => "movimientos#index", as: :movimientos
  get "ingresos-y-egresos/excel" => "movimientos#excel", as: :movimientos_excel
  get  "reporte-diario" => "reporte_diario#show", as: :reporte_diario
  post "reporte-diario" => "reporte_diario#create"
  get "metricas"  => "metricas#index",  as: :metricas
  get "tiempos"   => "tiempos#index",   as: :tiempos

  get "analisis"                 => "analisis#index",          as: :analisis
  get "analisis/orden-compra"    => "analisis#shopping_list",  as: :analisis_shopping_list, defaults: { format: :csv }
  get "analisis/whatsapp"        => "analisis#whatsapp",       as: :analisis_whatsapp

  get    "agente" => "agent#index",   as: :agente
  post   "agente" => "agent#create"
  delete "agente" => "agent#destroy", as: :agente_reset

  resource :cart, only: [ :show ] do
    post   "items",         to: "carts#add_item",    as: :items
    patch  "items/:id",     to: "carts#update_item", as: :item
    delete "items/:id",     to: "carts#remove_item"
    post   "checkout",      to: "carts#checkout"
    patch  "name",          to: "carts#set_name",    as: :name
    post   "cliente-app",   to: "app_customers#create",  as: :app_customer
    delete "cliente-app",   to: "app_customers#destroy"
    post   "saldo-app",     to: "app_customers#pay",     as: :app_wallet_pay
    post   "items/:id/premio", to: "app_customers#reward", as: :item_reward
    post   "promo",         to: "carts#set_promo",    as: :promo
    delete "promo",         to: "carts#remove_promo"
  end

  resource :clip_payment, only: [ :create, :show, :destroy ], controller: "clip_payments"

  namespace :api do
    namespace :v1 do
      resources :products,    param: :id, only: [ :index, :show, :create, :update, :destroy ]
      resources :ingredients, param: :id, only: [ :index, :show, :create, :update, :destroy ]
      resources :sales,       only: [ :index ]
      get "ventas" => "sales#index"
      get "reporte"        => "reportes#day"
      get "reporte/semana" => "reportes#week"
      post "matriz/sync"  => "matriz#sync"
      get  "matriz/stock" => "matriz#stock"
      post "slack/events" => "slack#events"
      post "slack/interactions" => "slack#interactions"
    end
  end

  root "main#index"
end
