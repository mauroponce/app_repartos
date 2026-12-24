# Planificación de recorridos recurrentes

En empresas de agua, cada recurrencia indica día, vigencia, frecuencia, repartidor y orden habitual. El repartidor específico de la recurrencia tiene prioridad sobre el repartidor general del cliente. Las quincenales conservan su fecha de inicio y alternan semanas según esa fase.

Al materializar una visita se guardan el repartidor habitual aplicable, el orden habitual y la franja horaria. Cambiar luego la recurrencia afecta a las visitas futuras aún no materializadas. Las visitas recurrentes anteriores a esta función no reciben valores reconstruidos: si no tienen una instantánea permanecen sin asignación automática.

El repartidor efectivo es quien realiza la ruta ese día; puede ser el habitual, una cobertura configurada para una ausencia o un repartidor asignado por administración. Sin repartidor disponible ni cobertura, la visita queda pendiente de asignación. Los reintentos y visitas puntuales pueden usar el repartidor general del cliente; no se asignan por cercanía a otro repartidor.

El orden habitual define la secuencia inicial del recorrido: primero los órdenes informados y luego las visitas sin orden, con desempate determinista. El orden operativo es el de la ruta del día y puede cambiarse manualmente o mediante optimización explícita sin modificar la recurrencia. Las visitas incorporadas a un borrador existente se agregan al final sin reorganizar lo anterior.

La preparación automática no incorpora visitas a rutas publicadas, en curso o finalizadas ni crea una segunda ruta activa para el mismo repartidor. Las visitas afectadas quedan sin asignar para que administración decida cómo proceder. La planificación conserva productos, precios, envases y horarios congelados; no vuelve a crear visitas omitidas ni modifica cierres.

Al registrar una ausencia con reasignación, la ausencia y todos los cambios de recorridos se guardan juntos. Si una ruta está en curso, finalizada, tiene visitas cerradas o el reemplazo tiene una ruta incompatible, se rechaza la operación completa y se informa el motivo. El evento conserva el administrador responsable. Una reasignación puntual consolida únicamente rutas del repartidor elegido y conserva la secuencia interna de cada recorrido.

En agua se pueden publicar visitas con ubicaciones pendientes o sin coordenadas y sin vehículo asignado; alcanza con un repartidor activo. El repartidor recibe el domicilio escrito y sólo dispone de navegación cuando hay coordenadas válidas. La optimización ordena las visitas ubicadas y conserva las posiciones de las que no tienen coordenadas. Las distancias y horarios son aproximados si faltan ubicaciones; se usan estimaciones de viaje, sin inventar pines. La búsqueda y revisión opcional de ubicaciones sigue disponible.

Las empresas de otros rubros conservan el planificador geográfico y su comportamiento anterior.
