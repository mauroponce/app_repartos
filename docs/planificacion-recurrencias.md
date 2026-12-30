# Preparación automática de recorridos

Solid Queue ejecuta `PrepareDeliveryDayJob` cada hora. Para cada empresa, en su zona horaria, encola una preparación entre dos y tres horas antes de la salida. `Planning::PrepareDay` trabaja sólo sobre hoy o mañana y serializa por empresa; `Planning::MaterializeDayStops` respeta la recurrencia semanal o quincenal y el índice único de visita por recurrencia y fecha. Si una tarea falla, Solid Queue la reintenta; el ingreso a la PWA también puede recuperar la jornada actual cuando el repartidor aún no tiene un recorrido disponible.

El planificador reutiliza el repartidor habitual y aplica una cobertura válida de ausencia. En agua, cada visita conserva la instantánea del repartidor y orden habituales de su recurrencia; no se asigna por cercanía a un repartidor arbitrario. Sin cobertura o destino elegible, la visita permanece sin asignar. En reparto general se usan los grupos geográficos y límites de capacidad existentes. Ningún planificador crea una segunda ruta si ya hay una ruta incompatible del mismo repartidor y fecha.

`stops.assignment_locked` conserva una asignación o desasignación administrativa explícita. La preparación automática la respeta; «Distribuir visitas» puede reconsiderar las visitas sin asignar por decisión expresa. Al cancelar un recorrido por ausencia sin cobertura o por desactivación del repartidor, las visitas pendientes vuelven a ser elegibles para planificar.

Una recurrencia nueva para hoy se materializa al guardarla desde Clientes o al sincronizarla desde la PWA. `Planning::SyncCustomerToday` limita ese trabajo a las recurrencias del cliente, reutiliza la ruta existente y habilita una ruta nueva sólo si supera los controles operativos.

Una ruta nueva sin orden habitual usa el optimizador existente. Si hay orden conocido, se respeta. Las visitas adicionales se insertan entre posiciones pendientes según distancia y ventanas horarias, conservando el orden relativo previo; en ejecución se protege también la próxima visita pendiente. Las estimaciones se recalculan, y una optimización completa permanece como acción contextual explícita.

Una ruta válida pasa técnicamente de `draft` a `published` mediante `DeliveryRoute#make_available!`, con los controles y evento existentes. No hay publicación administrativa. Ambos estados son editables antes de comenzar; `in_progress` sólo admite las incorporaciones autorizadas, y `completed`, `cancelled` o una ruta rendida no reciben cambios automáticos. La rendición conserva su estado independiente.

Los cambios confirmados se reflejan en la PWA por la consulta y actualización periódica existentes. Un dispositivo sin conexión conserva su hoja local hasta reconectarse. Las operaciones pendientes siguen pasando por las validaciones de `DriverSync` y el UUID `operation_id`; la preparación no altera cierres, cobros, ventas, movimientos ni conciliaciones.

Al cambiar una recurrencia de agua, las visitas futuras automáticas aún pendientes actualizan sus preferencias y instantáneas. Una asignación puntual distinta del repartidor habitual se conserva. Las visitas con decisiones manuales, remitos o cierres no se reconstruyen. Las visitas históricas permanecen intactas.
