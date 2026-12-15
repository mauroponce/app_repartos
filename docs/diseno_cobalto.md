# Identidad visual Cobalto

## Espacios de trabajo diarios

La administración v2 usa los cuatro módulos superiores del HTML aprobado y un menú lateral contextual. Planificar rutas y Seguimiento comparten un espacio continuo con barra superior de 62 px, sidebar de 194 px en escritorio normal y panel operativo de `clamp(310px, 27%, 335px)` junto al mapa. En móvil, el menú se abre en un diálogo nativo. Los colores siempre van acompañados de texto o iconos.

Planificar y Seguimiento dedican el resto del espacio al mapa Leaflet. Comparten geometría, cabecera, fila de contexto y desplazamiento interno. En Planificar la lista se desplaza y el pie de acciones permanece accesible; las opciones de salida, origen, regreso y vehículo se abren a demanda. En móvil, Ver mapa / Volver a la ruta conserva selección, foco y desplazamiento. La presentación administrativa procede de `app/assets/stylesheets/admin_v2.css` y sus ajustes de integración en `admin_v2_bridge.css`; las otras superficies siguen usando sus estilos Cobalto.

RutaHoy usa una sola identidad, **Cobalto**, con exactamente dos modos: **Oscuro** y **Claro**. La administración v2 abre en claro cuando aún no hay preferencia; acceso, Plataforma y PWA conservan su apertura oscura. No hay personalización por empresa ni modo automático. La preferencia se guarda solo en este navegador y origen bajo `rutahoy:theme:v1` como `dark` o `light`; un valor inválido vuelve al modo inicial de la superficie y un fallo de almacenamiento permite seguir cambiando el modo en memoria. No se guarda información personal ni requiere migración.

## Contrato para nuevas pantallas

`app/assets/stylesheets/cobalto.css` conserva las variables semánticas de acceso, Plataforma y repartidor. El administrador v2 usa la cascada extraída del HTML aprobado para mantener su presentación. En superficies nuevas, usar las variables compartidas `--canvas`, `--surface`, `--stroke`, `--text`, `--link`, `--primary`, `--success`, `--warning` y `--danger` según el contexto. Cada estado usa texto o ícono además del color. Un resultado confirmado es verde; una incidencia, intento sin entrega o parcial que requiere atención es ámbar; un error o acción destructiva es rojo.

`<html data-theme>` y `color-scheme` se fijan antes del primer pintado con `app/javascript/theme_boot.js`, un recurso externo compatible con la CSP. Administración v2 declara su inicio claro con `data-default-theme`; las demás superficies conservan el inicio oscuro. El interruptor v2 y `shared/theme_switch` escriben la misma preferencia. El evento `rutahoy:theme-changed` permite actualizar controles que no responden a CSS. El cambio no navega, no vuelve a crear Leaflet ni afecta formularios, selección, colas offline o GPS. Las pestañas del mismo origen se sincronizan cuando el navegador lo permite.

Las teselas OSM pueden recibir un filtro **solo en su capa** en oscuro; marcadores, fotos, firmas, controles y atribución mantienen sus colores y datos. Las líneas simultáneas usan tonos de cobalto, números y mayor grosor para la hoja seleccionada. No se inventan trazados. La PWA precachea CSS y script de tema junto con su shell pública; el cache no depende del modo o usuario, y no contiene HTML privado ni teselas externas.

Los comprobantes en pantalla usan el modo elegido. `@media print` fuerza papel blanco, texto oscuro y estados legibles en escala de grises, sin filtros sobre evidencias. Comprobar ambos modos en escritorio y móvil, foco de teclado, controles, formularios dinámicos, impresión y contraste de al menos 4,5:1 para texto normal y 3:1 para controles esenciales.
