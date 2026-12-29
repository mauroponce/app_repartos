# Distribuidora ficticia: recorrido aislado

Usar únicamente una base de test nueva con nombre `rutahoy_test_*`. Nunca ejecutar estos archivos en development o producción. Los datos son ficticios.

1. Preparar la base con `RAILS_ENV=test RUTAHOY_TEST_DATABASE=rutahoy_test_firstwater_YYYYMMDD bin/rails db:prepare` y ejecutar `bootstrap_first_water.rb` con `bin/rails runner` en ese entorno.
2. Iniciar Rails con esa misma base. Definir `RUTAHOY_E2E_BASE_URL` y, si hace falta, `RUTAHOY_E2E_CHROME` para los scripts de Playwright.
3. Ejecutar `first_water_onboarding.js`, generar el XLSX con `build_first_water_workbook.rb` mediante `bin/rails runner`, importar los 100 clientes con `first_water_import.js` y luego ejecutar `prepare_first_water.rb` con `bin/rails runner`.
4. Ejecutar, en orden: `first_water_planning.js`, `first_water_driver_offline.js`, `execute_first_water.rb`, `first_water_finish_routes.js`, `first_water_reconciliation.js`, `first_water_resolve_sync.js`, `first_water_transfer.js`, `first_water_analysis.js`, `first_water_retire_product.js`, `verify_first_water.rb`.

Para validar varios cierres móviles offline sin alterar los totales del escenario principal, repetí los pasos 1–3 en **otra base aislada**, ejecutá `first_water_planning.js`, `first_water_mobile_flows.js` y `verify_first_water_mobile.rb` en ese orden. Este segundo recorrido cubre efectivo, transferencia pendiente, envases, visita fallida, cierre y reapertura offline, sincronización y reintento.

En esa segunda base, ejecutá después `first_water_additional_mobile.js` y `verify_first_water_additional_mobile.rb`. Verifican una entrega parcial con visita pendiente, un repaso, una reprogramación y dos visitas sin compra.

Finalmente, en la misma base ejecutá `first_water_mobile_commerce.js` y `verify_first_water_mobile_commerce.rb`. Verifican desde la PWA un pedido futuro, una venta espontánea, un cobro independiente y el alta de un cliente.

La importación V2 de los 100 clientes se confirma desde Super Admin. Los archivos Ruby todavía completan repartidores, vehículos, recurrencias, aperturas y la mayoría de los cierres mediante modelos y servicios. Por eso el recorrido automatizado aún no valida todas las acciones de la PWA. Un cobro ficticio incompatible con un saldo a favor se rechaza de manera intencional y después se concilia desde Administración.
