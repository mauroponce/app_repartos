---
name: driver-pwa
description: Usar al desarrollar vistas móviles del repartidor, Service Worker, IndexedDB/localStorage offline o endpoints de cierre de parada.
---

# PWA del repartidor

Consultar [visión](../../../docs/product-vision.md) y [agua](../../../docs/water-delivery.md). Mantener aislamiento por empresa y repartidor en servidor y almacenamiento local; verificar identidad y asignación en cada mutación. No reutilizar datos de otra sesión. La cola antigua sin dueño verificable queda en cuarentena.

## Cierre y sincronización

- En `driver_visit_only` la PWA muestra recorridos, visitas y excepciones sin ventas, cobros, envases ni carga. «Terminé de repartir» confirma solo visitas elegibles visibles; un repaso requiere confirmación individual expresa. `visited` nunca implica sin compra ni productos entregados. «Deshacer» para visita, repaso o cierre rápido sin compra conserva la operación original y valida versión, asignación y rendición en el servidor. Sin compra solo se reabre si no dejó ventas, cobros, envases, evidencia ni incidencias.
- La visita seleccionada es una preferencia local por empresa, repartidor y jornada; navegar o cambiar de posición no confirma resultados. El alta de cliente y de visita puntual puede estar habilitada en `driver_visit_only`; la visita queda en la cola offline y aparece en el recorrido al sincronizar. La recurrencia requiere confirmación aparte. La confirmación conjunta no está habilitada cuando la empresa requiere registro comercial.
- El alta móvil de agua admite nombre vacío si el domicilio identifica al cliente. «Usar mi ubicación» solicita GPS solo al tocarse y acepta como pin confirmado una precisión de hasta 15 metros; una señal peor deja el domicilio para geocodificación posterior. La recurrencia elige días expresamente en el mismo alta y puede sugerir al repartidor actual sin fijarlo. Los accesos contextuales de la lista reutilizan las operaciones idempotentes de visita y excepción.
- La venta habitual rápida usa precios y cantidades congelados, sin inferir cobros ni envases. La operación compacta agrega cobro y retornos expresos sobre el mismo cierre offline; las variantes usan el formulario completo y las validaciones de dominio existentes.

- Ambos perfiles admiten entregada, parcial, no entregada y reprogramada; sólo `water_delivery` admite sin compra. General usa bultos y mercadería pendiente; agua registra bidones entregados y pendientes confirmados por formato, vacíos retirados, venta y pagos en efectivo y/o transferencia. La transferencia espera revisión administrativa.
- IndexedDB guarda la hoja y operaciones/evidencias para trabajar con la hoja abierta sin conexión. Cada operación lleva UUID `operation_id`. Reenviar el mismo ID del mismo repartidor devuelve el resultado previo sin volver a aplicar; un segundo cierre con otro ID puede entrar en conflicto si la parada ya fue cerrada.
- **Pendiente:** guardada localmente sin confirmación; reconectar y sincronizar. **Rechazada:** requiere atención, no se aplica automáticamente. En general se puede intentar un nuevo cierre; en agua se necesita conexión, datos actuales y parada aún pendiente para revisarlo. No todos los rechazos son recuperables desde el teléfono.
- **Conciliada:** administración puede marcar como duplicado un cierre rechazado o en conflicto únicamente si hay un cierre confirmado para esa parada, con motivo y vínculo al cierre aplicado. No se aplica el duplicado. Otros casos requieren revisión manual.
- Las evidencias tienen su propia cola: pueden quedar pendientes o rechazadas incluso si la operación ya se resolvió. No suponer que conciliar un cierre resuelve o recupera los archivos; revisarlos por separado.
- Si vence o cambia la sesión, recuperar conexión e iniciar sesión con la misma identidad antes de sincronizar. El cierre de sesión requiere conexión y se bloquea mientras haya operaciones o evidencias pendientes/rechazadas. No borrar datos del navegador para resolver una cola sin investigar. Para agua, el shell genérico permite reabrir offline una hoja descargada; la autorización local depende del control del dispositivo y una revocación remota se detecta al reconectar. Validar también en dispositivos físicos.
