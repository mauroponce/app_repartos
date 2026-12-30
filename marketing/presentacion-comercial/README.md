# Presentación comercial de RutaHoy

`index.html` y `styles.css` son la fuente editable. El PDF A4 de seis páginas se genera con Playwright y Chromium, sin recursos externos. La presentación general usa ejemplos actuales de la demo de agua y soda con datos ficticios; el cierre de visita conserva una captura del perfil general.

La versión de seis páginas para distribuidoras de agua y soda está en `agua-soda/`. Se genera con `node agua-soda/generar-pdf.mjs` desde este directorio y produce `agua-soda/RutaHoy_Agua_y_Soda.pdf`.

## Material pendiente de actualización

El mensaje de `index.html` está actualizado. Antes de compartir un PDF general, revisar:

- `capturar.mjs` usa rutas y títulos antiguos; actualizarlo antes de obtener capturas nuevas del perfil general.
- La captura `capturas/cierre.jpg` y las imágenes antiguas sin uso en `capturas/` necesitan recaptura si se desea una presentación general completamente actual. El HTML usa imágenes de agua y soda identificadas como tales.
- El PDF general (`RutaHoy_Presentacion_Comercial.pdf`) se generó con el HTML actualizado; antes de compartirlo, revisar la captura de cierre del perfil general indicada arriba. La presentación de agua usa su propio guion actualizado.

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

## Capturas y PDF de agua y soda

Usá una base **nueva y exclusiva** `rutahoy_test_<identificador>` con `RAILS_ENV=test`; no apuntes a desarrollo ni producción. Con las credenciales demo en variables de entorno, ejecutá `db:create db:schema:load localities:load`, `PROFILE=water bin/rails demo:prepare` y `PROFILE=water bin/rails runner marketing/presentacion-comercial/personalizar_demo.rb` en esa base. Compilá recursos y levantá Rails en un puerto local aislado como se describe arriba.

Para obtener un recorte del informe real, creá un `IntelligentReport` diario de esa empresa demo en la misma base, ejecutá `refresh!` y guardá el HTML de `IntelligentReportMailer.summary` en un archivo temporal. No envíes el correo. Desde este directorio, pasá su ruta absoluta como `DEMO_REPORT_HTML` junto con `DEMO_URL` y las credenciales a `node capturar-agua-soda.mjs`. El script captura Repartos, la lista móvil y el informe en `agua-soda/imagenes/`.

Ejecutá `node agua-soda/generar-pdf.mjs` y revisá las seis páginas, los enlaces y la legibilidad antes de compartir el PDF. El correo es optativo y requiere activación, destinatarios y proveedor configurado en producción.
