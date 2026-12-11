# Escenario local para demostrar el piloto

En una base de **desarrollo aislada**, ejecutar:

```sh
docker compose exec -T web bin/rails demo:pilot
```

La tarea crea una empresa independiente, `distribuidora-demo-piloto`. Puede ejecutarse de nuevo: si encuentra su hoja `pilot:v1:published:1`, conserva todos los cambios hechos durante la demostración. No corre en producción ni mediante `db:seed`. Para empezar de cero, crear una base de desarrollo nueva y volver a ejecutar la tarea; no borrar empresas de una base compartida.

| Acceso | Correo | Contraseña local |
| --- | --- | --- |
| Administración | `admin@demo-piloto.test` | `Piloto-demo-2026` |
| Choferes | `juan@demo-piloto.test`, `camila@demo-piloto.test`, `martin@demo-piloto.test` | `Piloto-demo-2026` |

La empresa contiene 3 choferes, 36 clientes ficticios, 36 entregas del día actual y 20 de mañana. Del día actual hay dos hojas publicadas, una en borrador y ocho entregas sin asignar. Cinco entregas tienen resultado completo, una parcial, una fallida y el resto conserva estado pendiente. Una hoja tiene jornada declarada terminada con pendientes; otra muestra una reasignación auditada de Juan a Martín después de confirmar visitas. Hay incidencias generadas por los resultados parciales/fallidos. Los datos de mañana permiten recorrer el planificador desde la selección de pedidos hasta la publicación.

Las coordenadas son **puntos sintéticos de demostración**, marcados como tales en el contacto del cliente. No representan sus domicilios ilustrativos ni una geocodificación real. Se guardan como ubicación manual para practicar la interfaz. El cálculo vial requiere OSRM con cobertura de esos puntos y validación de ajuste a calles; si no está disponible, el mapa mantiene marcadores y el flujo manual sin kilómetros o geometrías inventadas. No hay tráfico en vivo ni perfil para camiones. La jornada máxima de 480 minutos es un ajuste explícito de esta empresa demo, no una estimación histórica.

Para grabar el flujo, abrir **Planificar rutas** con la fecha de mañana, crear una hoja con los pedidos disponibles, asignar chofer, calcular u optimizar si OSRM está operativo, revisar y publicar. En **Operaciones**, cambiar a la fecha actual para mostrar avance, incidencias, cambio de chofer y cierre. La recepción en la PWA requiere sincronización; una jornada declarada terminada no transforma las visitas pendientes en fallidas.

Antes de un piloto real hay que geocodificar y verificar cada domicilio, comprobar la cobertura vial y el ajuste de OSRM, configurar una fuente de teselas OSM autorizada para el volumen previsto y hacer pruebas físicas en Android y iPhone.
