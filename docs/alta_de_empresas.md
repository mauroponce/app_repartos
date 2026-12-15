# Alta de empresas

**Procedimiento actual para el operador de RutaHoy.** El objetivo es incorporar una empresa en menos de dos minutos sin intervención técnica ni despliegue; ese tiempo aún debe medirse con operadores reales. La [arquitectura multiempresa](arquitectura_multiempresa.md) define el dominio compartido y la separación de cuentas.

1. Iniciar sesión como administrador interno en `/plataforma/session/new`. La cuenta de plataforma se prepara con la tarea `platform:bootstrap` según [producción](produccion_ubuntu.md); nunca usar cuentas demo allí.
2. Abrir **Empresas → Crear empresa**. Si existe un prospecto en el CRM, puede iniciarse desde su ficha y confirmar expresamente la vinculación. Ingresar nombre comercial, provincia y zona horaria (por defecto `America/Argentina/Buenos_Aires`); nombre y apellido, email y contraseña inicial del administrador principal. El email debe ser único en toda la aplicación. El alta, el vínculo y el historial comercial forman una transacción; un error no deja una empresa a medias. No se pide dominio, subdominio ni identificador técnico.
3. En el detalle, verificar nombre, administrador, email y enlace de acceso. Copiar el enlace con el botón o manualmente. Entregar la contraseña inicial por un canal seguro; el sistema no la muestra después. Cerrar la sesión de Plataforma antes de comprobar el acceso del nuevo administrador.
4. El administrador entra en la aplicación compartida con su email. Importa clientes y productos, revisa ubicaciones y unidades, da de alta repartidores y vehículos, carga pedidos o recurrencias, prepara un borrador en **Planificar rutas**, lo revisa y lo publica explícitamente. Guardar o calcular no publica. Ver [planificador](planificador.md) y [guía de cinco camionetas](guia_cinco_camionetas.md).
5. Cada repartidor inicia sesión en `/repartidor` con conexión, espera la descarga y la preparación offline y, si corresponde, instala la PWA desde ese origen. Las hojas se descargan después de publicarse y las visitas locales se confirman tras sincronizar. Ver [PWA](pwa_offline.md).

El enlace de producción previsto es `https://app.rutahoy.com/session/new`, con `APP_HOST=app.rutahoy.com` en ese entorno. En local se usa el host local. Un subdominio propio del cliente es opcional: su proveedor puede configurar una **redirección HTTPS** a `https://app.rutahoy.com`; CNAME solo no realiza esa redirección. RutaHoy no configura ni valida esos dominios durante el alta.

La empresa creada puede iniciar un piloto sin venta. La contratación se confirma después desde la ficha del prospecto con precio, moneda y fecha explícitos; también se puede confirmar durante el alta si ya existe un acuerdo. Ver [proceso comercial](proceso_comercial.md).

## Evolución pendiente: invitaciones

La contraseña inicial sigue operativa. En una etapa futura, el operador cargará el nombre y email; RutaHoy enviará una bienvenida con enlace de activación seguro, de un solo uso y con vencimiento; el administrador definirá su contraseña y entrará a configurar la operación. Deben contemplarse reenvío y protección contra abuso. Después podrá reutilizarse para supervisores y repartidores. No hay aún envío de bienvenida ni infraestructura de invitaciones.
