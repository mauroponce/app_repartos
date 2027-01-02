# Identidad visual por empresa

Super Admin edita el nombre, el nombre corto de la PWA (hasta 16 caracteres) y el logo desde la empresa. El logo acepta PNG, JPEG o WebP, hasta 5 MB y 4096 px por lado. La vista previa se muestra antes de guardar. Active Storage guarda el original y las variantes en el servicio configurado: R2 en producción (`ACTIVE_STORAGE_SERVICE=cloudflare_r2` por defecto) y disco en desarrollo y test. Al reemplazar o eliminar, Active Storage purga los blobs y variantes anteriores mediante Solid Queue.

`BrandIdentity` centraliza nombre, título y URL del logo. El panel y la PWA usan la identidad de la empresa autenticada; Super Admin y las pantallas sin empresa identificada usan RutaHoy. Las imágenes requieren sesión de la misma empresa o de Super Admin y no se almacenan en cachés compartidas.

Cada manifiesto PWA requiere un repartidor autenticado, lleva el ID de su empresa en `id` y `start_url` y se sirve con `Cache-Control: private, no-store`. El acceso directo de una empresa no abre la jornada de otra. El shell offline conserva el nombre y una copia pequeña del logo en el contexto local del repartidor; al cambiar de cuenta, la PWA bloquea el contexto anterior.

Los navegadores y sistemas operativos pueden conservar el nombre y el icono de una PWA ya instalada. Después de cambiar la identidad, el repartidor debe abrirla con conexión para actualizar el manifiesto; si el acceso directo sigue mostrando el icono anterior, debe quitarlo e instalarlo de nuevo. Las operaciones offline pendientes deben sincronizarse antes de cerrar sesión o desinstalar la aplicación.
