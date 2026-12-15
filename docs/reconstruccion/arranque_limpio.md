# Arranque local de la reconstrucción

La rama de trabajo parte de `a47e9bb0aee02ea70111b4659555605e800a54da`. Los comandos siguientes crean **una base nueva** con negocio y Solid Queue y no modifican las bases históricas. Requieren Docker Compose y un nombre exclusivo; cambialo si ya existe.

```bash
docker compose up -d db
docker compose exec -T db createdb -U repartos --maintenance-db=postgres rutahoy_v2_checkout_principal
docker compose run --rm --no-deps -e RAILS_ENV=development -e DATABASE_NAME=rutahoy_v2_checkout_principal web bin/rails runner bin/reconstruction-migrate-empty
docker compose run --rm --no-deps -e RAILS_ENV=development -e DATABASE_NAME=rutahoy_v2_checkout_principal web bin/rails db:abort_if_pending_migrations
docker compose run --rm --no-deps -e RAILS_ENV=development -e DATABASE_NAME=rutahoy_v2_checkout_principal web bin/rails demo:v2
docker compose run --rm --no-deps -p 127.0.0.1:3011:3000 -e RAILS_ENV=development -e DATABASE_NAME=rutahoy_v2_checkout_principal web bin/rails server -b 0.0.0.0 -p 3000
```

La aplicación abre en `http://127.0.0.1:3011`. `demo:v2` instala una empresa con ejemplos y otra vacía de forma idempotente. El alta de una empresa real se hace desde Plataforma. Para procesar trabajos en otro terminal, ejecutá `docker compose run --rm --no-deps` con las mismas variables de base y el comando `bin/jobs start`.

La estructura anterior queda disponible en Git y sus bases permanecen intactas. Para consultarla, creá un worktree separado en el SHA inicial y usá las variables de base antiguas que correspondan a esa instalación. En una actualización con datos, la migración de línea de base comprueba que el esquema anterior esté completo y conserva sus tablas; si falta historial o alguna tabla, se detiene. La transición de una cola separada requiere además el procedimiento explícito de [producción Ubuntu](../produccion_ubuntu.md).

La verificación anterior de dos bases queda registrada en los catálogos históricos `catalogo-*-20261215.json`. La configuración vigente usa una sola base y la migración `20261215000000_create_solid_queue_in_primary.rb`.
