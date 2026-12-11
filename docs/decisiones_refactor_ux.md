# Decisiones de UX y arquitectura para el piloto

El producto se organiza alrededor de **Planificar rutas** y **Centro de operaciones**. Las pantallas de Clientes, Productos, Flota y Configuración proveen datos; la edición de una obligación o el historial de una hoja quedan como detalles secundarios. La decisión se evaluó sobre el flujo de una distribuidora de cinco camionetas y 60 entregas por día, no sobre la cantidad de tablas.

| Flujo | Decisión | Motivo y resultado |
| --- | --- | --- |
| Planificación diaria | Conservar el espacio de trabajo Rails/Turbo y simplificar la fecha | Ya reúne bandeja, mapa Leaflet y hojas; las fechas rápidas y el campo de fecha ahora comparten la misma protección de cambios sin guardar y restauran filtros al volver. |
| Alta rápida | Reemplazar el asistente de cuatro pasos por un formulario contextual | Cliente, trabajo, fecha y destino caben en un panel; la recurrencia y el cliente nuevo se despliegan solo al elegirlos. El botón de guardado permanece visible y el error conserva los campos. |
| Optimización individual | Conservar OSRM y separar propuesta de publicación | Un cálculo evalúa el orden vigente, optimizar genera una propuesta y publicar exige confirmación. El antiguo botón avanzado que podía iniciar una publicación automática ahora guarda un borrador con propuesta. |
| Varios vehículos | Conservar VROOM como opción secundaria | El servicio es opcional; su resultado se guarda en borradores para revisión por hoja. No bloquea la planificación manual ni OSRM individual. |
| Editor anterior de hojas | Limitarlo a metadatos y retirar una vista parcial sin uso | El estado y las reasignaciones publicadas pasan por servicios con revisión y auditoría; no se puede publicar con un cambio directo de `status`. |
| Operaciones | Conservar el mapa y las acciones contextuales, compactar el resumen | Cuatro cifras principales dejan más espacio al mapa. El desglose de pedidos y visitas queda accesible sin perder su estado al actualizar Turbo. |
| Clientes, productos y flota | Simplificar las listas | Se retiraron tarjetas de métricas decorativas antes del directorio. La búsqueda de clientes usa `CustomerLookup` tanto en el directorio como en el alta rápida. |
| Recurrencias, cierre, PWA y auditoría | Conservar los servicios transaccionales existentes | Ya separan plantilla y ocurrencias, resultados confirmados y datos offline, y registran versiones y autoría. Reescribirlos sin un problema concreto aumentaría el riesgo del piloto. |

No se agregaron migraciones en esta iteración. Las migraciones previas que retiraron módulos ajenos al MVP y crearon vehículo, alta rápida y clave de preparación recurrente siguen siendo parte de la instalación desde cero. El recorrido vial solo existe con geometría OSRM vigente; las posiciones requieren consentimiento y la PWA puede trabajar sin GPS. El perfil OSRM es automóvil y la cobertura preparada es AMBA. Los resultados de Chromium y los benchmarks locales no validan Android, iPhone ni latencia de producción.

La guía operativa para una jornada completa está en [Cinco camionetas](guia_cinco_camionetas.md). El escenario local reproducible, sus datos sintéticos y las mediciones se describen en [Demo piloto](demo_piloto.md).
