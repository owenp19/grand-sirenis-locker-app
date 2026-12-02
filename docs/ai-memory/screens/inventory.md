# inventory.md — Memoria de pantalla

## Objetivo
Gestión de lockers (`#lockers`): pestañas Inventario y Colaboradores, búsqueda, filtros por bloque/estado, paginación y acciones de gestión.

## Archivos
- `public/assets/js/app.js` — `lockersManagement()`, `tableLockers()`, `tablePeople()`, `filterControls()`.
- `public/assets/css/management.css` — hero, chips, tabs tipo pill y tabla.
- `public/api.php` + `private/export_excel.php` — exportación XLSX admin-only (`resource=export&type=inventory`) con plantilla `private/templates/gestion_lockers.xlsx`. JSON operativo separado (admin-only, sin PII sensible/snapshots, no respaldo BD completo).

## UI (2026-11-25 / 2026-11-29)
- Hero navy con contadores: total de lockers, disponibles y no disponibles.
- Acciones “Exportar Excel” y “Asignar locker” en el hero; botón `⚠ Requieren atención (n)` filtra intervención.
- Pestañas Inventario/Colaboradores como control segmentado tipo pill.
- “Requieren atención”: vista en Gestión de lockers (sin tabla nueva) con estados existentes `Sin llave`, `Dañado`, `Bloqueado`, `Revisión`; contador, resumen por condición, filtro bloque, búsqueda por número, botón `Gestionar` abre detalle/flujo existente. `Ocupado` no se marca automáticamente.
- Tabla en tarjeta con encabezados en mayúsculas y hover por fila.
- Responsive: hero apilado y pestañas a ancho completo en móvil.

## Reglas
- Los filtros y la paginación conservan su lógica existente.
- No se modifican datos desde esta vista sin pasar por los modales existentes.
- Transacción de asignación: `do_action()` confirma con `commit()` antes de retornar `certData` (acta); el movimiento de auditoría se guarda en la misma transacción y `SELECT FOR UPDATE` evita asignaciones duplicadas bajo concurrencia.
- Acta de asignación: `POST api.php?resource=assignment-certificate` valida CSRF (`X-CSRF-Token`), método POST, admin y `locker_id`; consulta el casillero asignado por identificador exacto (nunca último global) y devuelve `certData`. El acta se abre en `public/assets/certificate.html`: formato 2 páginas carta (215.9×279.4 mm), reglamento completo, `LOCKER: <id exacto>`, logo oficial, autocompletado por `sessionStorage` con `textContent`, impresión/PDF por navegador. Día/año y firma receptor manuscritos; sin firma admin. Migración `007_locker_document_phone.sql` agrega `document`/`phone`.

## Corrección de asignación/liberación (2026-11-28)
- Causa del estado "sigue disponible": `submit()` hacía `await load(false)` (actualiza `S.lockers` pero **no repinta**) y luego llamaba `showCertificate(result.certData, …)` incluso en `release`, `edit`, `status`, etc., que no devuelven `certData`. Ese `TypeError` cancelaba el refresco visual; al reintentar, el locker ya estaba Asignado en MySQL y el endpoint devolvía **409** ("Ese locker ya no está disponible" / "Este locker ya no está asignado").
- `submit()` ahora repinta tras cada escritura (`await load(false,true); render()`), muestra el acta solo cuando existe `certData` y, si hay error, refresca el estado antes de reintentar.
- `load(refresh,force)` incorpora un contador de secuencia: una carga forzada posterior descarta respuestas en vuelo leídas antes de la escritura. Evita el estado obsoleto por eventos `broadcast`/`visibilitychange` concurrentes.
- Modal: el `<form id="operationForm"]>` es el hijo flex real de `.modal`; sin `display:flex; min-height:0` el `.modal-body` no podía desplazarse y los campos inferiores quedaban inalcanzables. Se añadió `flex:1 1 auto; min-height:0; overflow-y:auto` en `.modal-body` y `flex:0 0 auto` en head/foot. `body.modal-open` sigue con `overflow:hidden`.
- El campo Teléfono del modal de asignación ahora es `required` en el frontend, igual que la validación `field($d,'phone',30,true)` del backend.
- Verificado con Playwright real (sesión aislada, 1280×620): scroll del modal, acta tras asignar, tabla en "Asignado" sin recargar, tabla en "Disponible" tras liberar y **0 errores 409**. Datos de prueba restaurados.

- 2026-11-29: Detalle de locker asignado (admin) permite “Reimprimir acta”: reutiliza `api.php?resource=assignment-certificate` + `assets/certificate.html`; sin nueva asignación/movimiento/PII en URL.
- 2026-11-29: Detalle locker incluye pestaña “Historial del locker”: GET `api.php?resource=locker-movements&locker_id=&limit=&offset=` (PDO, paginado 10, orden `created_at DESC,id DESC`), incluye traslados origen/destino; muestra fecha/tipo/descripción/estado anterior-posterior/responsable; sin PII ni snapshots. Botón “Cargar más”, estado vacío.

## Corrección transfer (2026-11-29)
- `public/api.php` rama `transfer`: ahora transfiere `document` y `phone` al destino y los limpia en origen (`document=NULL, phone=NULL`), conservando bloqueo ordenado, transacción, validación origen Asignado/destino Disponible, historial `Traslado` y snapshots.

## Corrección reconcile (2026-11-29)
- `public/api.php` rama `reconcile`: al retirar titular (estado distinto de `Asignado`) limpia también `document=NULL, phone=NULL`; si conserva/valida `Asignado` no toca datos personales. Transacción, rollback e historial intactos.
- Verificado con integración real (login/API/DB, datos ficticios 1-01→1-02): destino recibió datos completos incl. document/phone; origen quedó sin datos personales actuales y estado Disponible; movimiento conservado. Traslado a ocupado devolvió 409. Rollback con trigger `BEFORE INSERT movements` + `ROLLBACK_XFER` devolvió 503 y dejó ambos lockers intactos. Concurrencia paralela: 200+409, 1 movimiento, sin inconsistencia.

## Pruebas aisladas (2026-11-29)
- `scripts/setup-test-db.ps1`: crea DB `*_test/*_e2e` solo desde `db/schema.sql`+migraciones+156 lockers sintéticos; sin copia de bases reales, sin `Force/KeepExisting/SourceDb`; destino bloqueado si no termina en `_test/_e2e`. `run-e2e.ps1` valida destino y usa DB aislada.

## Acta PDF — corrección visual (2026-11-29)
- `public/assets/certificate.html`: el código `9-05` se sustituye por `LOCKER: <id exacto de la asignación>` (de `certData.locker_id`, con fallback `bloque-número`); el título va debajo del logo, centrado, en negrita y subrayado; se mantiene el logo oficial `grand-sirenis-original.brand.png`.
- Tipografía uniforme de 12 pt en reglamento, segunda página, etiquetas/datos de la tabla, identificación del locker y firmas; título 14 pt. Márgenes e interlineado ajustados sin bajar de 12 pt. Reglamento y cláusulas originales intactos; día/año y firma siguen manuales; no se imprimen admin/usuario/rol/correo.
- Verificado con Playwright: sin `9-05`, locker correcto, título debajo y centrado, 12 pt en todos los bloques, 2 páginas PDF, sin desbordamiento, campos autocompletados, 0 errores JS y botón de impresión invoca `window.print()`.

## Pestañas detalle/historial - corrección (2026-12-01)
- Causa: la clase `hidden` no existía en CSS; ambos paneles se mostraban a la vez y pulsar «Historial» no cambiaba nada. Se añadió `.detail-panel.hidden { display: none; }` en `app.css`. El timeline ahora solo aparece en su pestaña.
- `loadLockerTimeline` usaba el selector inexistente `.locker-tl-list` en el catch; corregido a `.locker-timeline-list`.
