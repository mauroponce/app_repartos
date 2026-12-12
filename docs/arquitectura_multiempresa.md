# Arquitectura multiempresa y dominios

**Decisión de arquitectura.** RutaHoy es una aplicación Rails compartida con una base PostgreSQL. La empresa se obtiene de `Current.user.company` tras autenticar al usuario; `Company.id` y las claves foráneas `company_id` son los identificadores internos. Los nombres comerciales pueden cambiar o repetirse. La columna `slug` se eliminó porque no participa en la autenticación ni en las URLs y obligaba a mantener un identificador comercial artificial.

## Acceso y roles

La estructura prevista es `rutahoy.com` para el sitio comercial y `app.rutahoy.com` para la aplicación. En la aplicación, `/admin` sirve a administradores y supervisores según sus permisos; `/repartidor` sirve la PWA; `/plataforma` sirve la administración interna de RutaHoy con `PlatformAdmin` y `PlatformSession`, separadas de las sesiones de empresas. Todos los usuarios de empresas ingresan con email globalmente único y contraseña en el mismo formulario. No se les pide empresa, código ni dominio. `APP_HOST` configura el host del entorno; `app.rutahoy.com` es la referencia de producción, no un dominio productivo verificado. Desarrollo y pruebas pueden usar localhost.

Los controladores administrativos y de repartidor toman la empresa del usuario autenticado y acotan consultas por ella. Un `company_id` recibido del navegador no determina la empresa de la sesión. Los roles y la validación del servidor siguen siendo obligatorios para cada acción. No hay selector de empresa ni usuarios de varias empresas. La cuenta de Plataforma no da acceso automático a datos de una distribuidora.

## PWA en un solo origen

El manifest y el Service Worker viven bajo `/repartidor` en el mismo origen que las sesiones y la API. IndexedDB separa descargas, operaciones y comprobantes por `company_id:user_id`. Las operaciones offline se confirman únicamente tras sincronizar con el servidor. Eliminar el `slug` de la revisión de trabajo no cambia la clave local, el protocolo ni las reglas de autorización. Ver [contrato PWA](pwa_offline.md).

## Dominio propio opcional

Un cliente puede configurar **fuera de RutaHoy** una redirección web HTTPS desde, por ejemplo, `https://repartos.suempresa.com.ar` hacia `https://app.rutahoy.com`. Su proveedor debe servir HTTPS válido en el origen y emitir la redirección. Un registro DNS CNAME por sí solo no redirige el navegador. Después de redirigir, la sesión y toda la navegación ocurren en el host de la aplicación. El alta de empresa no requiere DNS, certificado ni despliegue.

No se implementan subdominios por empresa, wildcard DNS, detección de tenant por hostname, certificados individuales, tablas de dominios ni white label. Esto mantiene un solo despliegue, origen PWA y procedimiento de alta. Solo reconsiderar si clientes reales y un caso comercial verificable justifican el soporte y la operación añadidos; revisar entonces seguridad de sesiones, CORS, Service Worker y aislamiento antes de cambiar el modelo.

**Estado de verificación:** el código y las pruebas locales implementan el acceso compartido y aislamiento. La configuración DNS, HTTPS y operación en un dominio productivo deben validarse durante un despliegue real; este documento no afirma que ya existan.

El CRM y las contrataciones son datos globales de Plataforma. Su ciclo comercial no altera `Company`, los usuarios ni la operación cuando se cancela una venta; ver [proceso comercial](proceso_comercial.md).
