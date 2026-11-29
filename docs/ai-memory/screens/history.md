# history.md — Memoria de pantalla

## Objetivo
Bitácora de movimientos (`#history`): historial de asignaciones, liberaciones, traslados, estados físicos, correcciones y validaciones, con búsqueda y exportación CSV.

## Archivos
- `public/assets/js/app.js` — `movementsPage()`, `filterControls('history')`, `pager()`.
- `public/assets/css/management.css` — hero, toolbar, panel y timeline.
- `public/api.php` + `private/export_excel.php` — exportación XLSX admin-only (`resource=export&type=history`, límite 10000) usando plantilla privada `private/templates/bitacora_movimientos.xlsx`. XLSX sin tablas estructuradas (AutoFilter de hoja) para evitar reparación de Excel.

## UI (2026-11-25)
- Hero navy con chips: total de registros, coincidencias y orden cronológico.
- Botón “Exportar Excel” en el hero.
- Barra de búsqueda en tarjeta propia.
- Timeline en panel con icono por tipo de movimiento, pill de locker, descripción y responsable.
- Responsive: hero apilado y metadatos en columna en móvil.

## Reglas
- No inventar registros históricos previos al sistema.
- Solo lectura; la exportación usa `data-action="exportHistory"`.
- Fase 14: paginación servidor en lotes de 20 (`dashboard?page=N&limit=20`, `LIMIT ? OFFSET ?` preparado)
  con botón "Cargar 20 más". La exportación CSV sigue siendo completa hasta 50 000 registros.
