# Presentación comercial de RutaHoy

`index.html` y `styles.css` son la fuente editable. El PDF A4 de seis páginas se genera con Playwright y Chromium, sin recursos externos. Las capturas JPEG son pantallas reales de la aplicación con datos ficticios de una base de prueba aislada.

La versión para distribuidoras de agua y soda está en `agua-soda/`. Se genera con `node agua-soda/generar-pdf.mjs` desde este directorio y produce `agua-soda/RutaHoy_Agua_y_Soda.pdf`.

## Material pendiente de actualización

El material no Markdown de este directorio refleja pantallas anteriores y no se actualizó en esta revisión. Antes de compartirlo, adaptar y revisar:

- `index.html`: referencias a Seguimiento e Historial y sus capturas; el control y rendición diarios están en Repartos / Tabla.
- `agua-soda/index.html`: textos de seguimiento e historial y capturas frente al circuito actual de agua, Cobranzas y rendición.
- `capturar.mjs`: usa `/admin/planificar`, `/admin/seguimiento` y `/admin/historial` y espera títulos antiguos; actualizar rutas, selectores y guion antes de ejecutarlo. Revisar también los scripts de generación de ambos PDF y `personalizar_demo.rb` contra los perfiles vigentes.
- Regenerar y revisar las capturas afectadas en `capturas/` y `capturas/agua/`, y luego ambos PDF (`RutaHoy_Presentacion_Comercial.pdf` y `agua-soda/RutaHoy_Agua_y_Soda.pdf`) a partir de las fuentes corregidas. Revisar visualmente todas las páginas y datos ficticios; no asumir que una captura vieja representa la pantalla actual.

## Editar y generar

1. Modificá textos en `index.html` y estilos/variables en `styles.css`. El contacto está en la última sección del HTML.
2. Instalá dependencias con `npm ci` desde este directorio. Requiere Google Chrome en `/usr/bin/google-chrome`, o definí `CHROMIUM_PATH`.
3. Ejecutá `npm run pdf`. El resultado es `RutaHoy_Presentacion_Comercial.pdf`.

## Actualizar las capturas

Usá una base **nueva y exclusiva** con nombre `rutahoy_test_<identificador>` y `RAILS_ENV=test`. Nunca corras estos comandos sobre desarrollo o producción.

1. Creá y cargá esa base con `bin/rails db:create db:schema:load localities:load` dentro del contenedor `web`, pasando `RAILS_ENV=test` y `RUTAHOY_TEST_DATABASE=<nombre>`.
2. Ejecutá `bin/rails demo:prepare` con `DEMO_ADMIN_EMAIL`, `DEMO_ADMIN_PASSWORD` y `DEMO_DRIVER_PASSWORD` definidos para la demo local. Después ejecutá `bin/rails runner marketing/presentacion-comercial/personalizar_demo.rb` con la misma base. Este segundo paso usa comercios ficticios, elimina teléfonos, asigna nombres a los cinco repartidores y deja una jornada finalizada con resultados variados y capacidad coherente.
3. Compilá los recursos con `bin/rails assets:precompile` en ese mismo entorno de prueba, para que las capturas usen el JavaScript actual. Levantá Rails de esa base en un puerto local separado; por ejemplo, `docker compose run -d --name rutahoy-marketing-pdf --no-deps -p 127.0.0.1:3101:3000 -e RAILS_ENV=test -e RUTAHOY_TEST_DATABASE=<nombre> -e PIDFILE=/tmp/rutahoy-marketing-pdf.pid web bin/rails server -p 3000 -b 0.0.0.0`.
4. Desde este directorio, ejecutá `DEMO_URL=http://localhost:3101 DEMO_ADMIN_EMAIL=<correo> DEMO_ADMIN_PASSWORD=<clave> DEMO_DRIVER_PASSWORD=<clave> npm run capturas`. Las credenciales sólo se pasan por variables de entorno y no se guardan en el material.
5. Una vez corregidos el guion y los selectores obsoletos indicados arriba, revisá las capturas y ejecutá `npm run pdf`. Antes de compartir el PDF, comprobá que el contenido de las pantallas siga reflejando funciones disponibles.

El sitio y contacto del PDF fueron proporcionados para este material: `http://www.rutahoy.com/` y WhatsApp `+54 11 6034-7665`. Si cambian, actualizá la última página antes de regenerar.
