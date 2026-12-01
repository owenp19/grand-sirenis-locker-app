# history.md — Memoria de pantalla

## Objetivo
Bitácora de movimientos (`#history`): historial de asignaciones, liberaciones, traslados, estados físicos, correcciones y validaciones, con búsqueda y exportación XLSX admin.

## Archivos
- `public/assets/js/app.js` — `movementsPage()`, búsqueda/paginación UI.
- `public/assets/css/management.css` — hero, toolbar, panel y timeline.
- `public/api.php` + `private/export_excel.php` — exportación XLSX admin-only (`resource=export&type=history`, límite 10000), plantilla `private/templates/bitacora_movimientos.xlsx`.

## Estado actual
- Paginación servidor en lotes (`dashboard?page=N&limit=20`, `LIMIT ? OFFSET ?`), botón “Cargar 20 más”.
- Exportación XLSX admin-only, máx. 10000 filas; no CSV. No inventar registros históricos.

## Reglas
- Solo lectura en UI; acción exportación `data-action="exportHistory"`.
- Contrastar con `api.php`/`export_excel.php` antes de cambios.
