# Evaluación de preparación comercial — 31/12/2026

**Estado: no preparado para piloto con una empresa real.** La suite completa del árbol de trabajo cerró con **772 pruebas, 6761 aserciones, 0 fallos y 0 errores** (692,56 s). Playwright completó una puesta en marcha ficticia y un cierre móvil offline con reconexión. Esta clasificación se revisará cuando una planilla real se importe sin trabajo manual significativo, la jornada offline se acepte en un Android físico y se verifiquen servicios y recuperación en el VPS sobre el SHA a publicar. El estado histórico de despliegue y restauración figura en [PILOT_VALIDATION.md](PILOT_VALIDATION.md); sus resultados no certifican automáticamente los cambios sin publicar de `main`.

## Funciones y escenarios revisados

| Flujo | Evidencia actual | Límite |
| --- | --- | --- |
| Alta y configuración | Super Admin crea empresa y administrador; edita depósito, localidades, permisos, informe y logo. La lista ahora indica datos mínimos faltantes. | El indicador comprueba presencia de datos; una primera jornada real todavía requiere validación. |
| Importación | El libro de agua V2 revisa altas, cambios, conflictos y recorridos antes de confirmar, con clave idempotente. Normaliza localidades localmente y permite buscar ubicaciones después. Admite nombre desconocido si hay código y domicilio. | V2 requiere plantilla XLSX y códigos de cliente; un CSV o exportación de Sheets exige preparación manual. Otros datos incompletos no siempre son importables. |
| Jornada automática | `PrepareDeliveryDayJob` corre cada hora; `Planning::PrepareDay` materializa, asigna y ofrece rutas sin publicar manualmente. La PWA puede recuperar una preparación faltante. | Reinicios, fallas de proveedor y carga simultánea necesitan ensayo operativo del despliegue vigente. |
| Repartidor | PWA con cola offline, UUID por operación y conciliación administrativa. El modo «solo recorridos» separa visita confirmada de venta o cobro. | Falta aceptación completa en Android físico sobre el SHA que se publique. |
| Soporte y diagnóstico | Historial, casos, contactos y resumen por empresa ya existen. Super Admin muestra visitas sin asignar, operaciones sin conciliar e informes con intento sin envío confirmado. | No hay vista unificada de trabajos fallidos de Solid Queue ni reenvío seguro de informes fallidos desde Super Admin. |
| Informes | Generación y envío optativo con datos disponibles y destinatarios activos. | Un intento de correo fallido queda sin `sent_at` y requiere intervención; no se debe afirmar entrega por el solo intento. |
| Demo | Perfil de agua aislado con 90 clientes y 3 repartidores; perfil general con 150 y 5. Reinicio restringido a empresas marcadas demo. | Falta el escenario de agua de 150 clientes distribuidos durante la semana solicitado para una demostración completa. |

## Hallazgos priorizados

- **P0:** no se confirmó una pérdida o mezcla de datos en la revisión estática realizada. Eso no reemplaza las pruebas pendientes.
- **P1 pendiente:** el importador de agua V2 todavía no recibe un CSV simple con datos parciales sin preparación; el costo de esa preparación debe medirse con una planilla real. No hay diagnóstico consolidado de trabajos fallidos de Solid Queue. El correo fallido no se reintenta automáticamente porque una entrega de resultado incierto podría duplicarse; el estado queda visible para revisión.
- **P2:** completar el escenario ficticio de agua de 150 clientes y mejorar la vista de excepciones por lote sólo después de validar la importación de una distribuidora concreta.

## Seguridad, rendimiento y operación

Brakeman detectó una advertencia en la creación de contactos de soporte. La entrada usa `permit` y `CompanyContact` valida que el usuario vinculado pertenezca a la empresa; se revisó como advertencia estática, no como autorización para omitir pruebas de aislamiento. No se modificaron datos de producción ni se desplegó. La recuperación de base y objetos R2, backups y secretos se describen en [DEPLOYMENT.md](DEPLOYMENT.md); repetir el ensayo aislado y cotejar archivos antes del primer cliente. La validación física sigue [first-customer-acceptance.md](first-customer-acceptance.md).

Medición local aislada en Ruby 3.4.13/PostgreSQL 16, con clientes ficticios, recurrencias distribuidas en cinco días y orden habitual; la jornada medida tiene el 20 % de los clientes. `Planning::PrepareDay` creó el número esperado de recorridos y una segunda ejecución no duplicó visitas ni rutas.

| Clientes / repartidores | Visitas del día / recorridos | Preparación | Repetición | Construcción de informe |
| --- | --- | ---: | ---: | ---: |
| 100 / 1 | 20 / 1 | 0,98 s | 0,40 s | 0,21 s |
| 500 / 5 | 100 / 5 | 1,97 s | 0,51 s | 0,13 s |
| 2.000 / 10 | 400 / 10 | 5,81 s | 0,07 s | 0,11 s |

La carga previa con `insert_all!` tardó 0,60 / 0,82 / 2,47 s; **no mide el importador XLSX, la geocodificación ni una carga de clientes reales**. Tampoco se midieron sincronizaciones concurrentes, tamaño del mapa, tiempos de respuesta HTTP ni el VPS. No extrapolar estos tiempos al servidor ni afirmar ahorro de tiempo o combustible sin una línea de base acordada con el cliente. El método del piloto está en [puesta_en_marcha_comercial.md](puesta_en_marcha_comercial.md).

## Comprobación visual aislada

Playwright recorrió en una base de prueba el alta de una empresa de agua con administrador y tres productos, la importación V2 de 100 clientes y la preparación automática de 90 visitas recurrentes asignadas a dos repartidores. También verificó el contexto de clientes y la planificación futura en escritorio. En móvil (320, 375 y 430 px), comprobó que el recorrido no desborde horizontalmente, el cierre conjunto sin conexión y la sincronización posterior de las tres visitas. Se inspeccionaron las capturas en `tmp/simplification-screenshots/`, incluidas `super-admin-inicio-operativo.png`, `primera-agua-recorridos-90.png` y `jornada-terminada-sincronizada-375.png`. La instalación real de la PWA y el uso prolongado offline requieren dispositivo físico.

## Condiciones para incorporar la primera empresa

Antes del piloto: recibir una planilla real, resolver sus excepciones y comprobar clientes, domicilios, días y repartidores habituales con la distribuidora; pasar la suite sobre el SHA a publicar; probar una jornada completa en Android físico, incluido cierre y reconexión; verificar en el VPS jobs, correo habilitado, LocationIQ, mapa PMTiles y R2; registrar backup y restauración aislada de PostgreSQL y objetos privados según [DEPLOYMENT.md](DEPLOYMENT.md). Durante el piloto, Mauro revisa diariamente sólo visitas sin asignar, operaciones rechazadas, informes sin envío confirmado y consultas del cliente; registra cada caso con el protocolo de soporte. Ante una falla, conserva el estado local del repartidor, evita repetir manualmente operaciones sin comprobar su `operation_id`, documenta el incidente y usa el procedimiento de recuperación del despliegue. La aceptación operativa se registra con [first-customer-acceptance.md](first-customer-acceptance.md).

## Intervención de Mauro

Revisar datos originales y excepciones de importación; validar los primeros recorridos con repartidores; resolver ausencias, operaciones rechazadas e informes no enviados; acompañar al cliente durante la prueba; confirmar el valor antes de iniciar el servicio pago. Administración no debe ingresar cada mañana para que una jornada normal exista.
