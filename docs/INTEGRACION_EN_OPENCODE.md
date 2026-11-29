# Grand Sirenis Locker App — Exportaciones Excel para comité

## Qué incluye

- `private/export_excel.php`: generador PHP completo mediante PhpSpreadsheet, con Excel XSLX, indicadores, fórmulas, gráficos y tablas con filtros.
- `private/templates/gestion_lockers.xlsx`: plantilla **sin datos personales**, basada en el informe de Gestión de lockers entregado.
- `private/templates/bitacora_movimientos.xlsx`: plantilla **sin datos personales**, basada en el informe de Bitácora entregado.

**No incluimos ninguno de los archivos XLSX originales cargados con datos reales.** Las plantillas sanitizadas se rellenan bajo demanda exclusivamente con los datos de MySQL, sin producir archivos persistentes en `public_html`.

## Requisitos (una vez)

Desde la raíz del proyecto, verificar extensiones de PHP (zip, xml, dom, gd, mbstring, fileinfo, etc.) y ejecutar:

```bash
composer require phpoffice/phpspreadsheet
```

Instalar/verificar la misma versión compatible con la versión real de PHP en Hostinger. Incluir `vendor/` en el despliegue **fuera de `public_html`** si Hostinger no permite ejecutar Composer allí.

## Integración dirigida en `public/api.php`

Conservar `require_login(true)`, `$isAdmin` y la comprobación de permisos **antes** de exportar.

Buscar el bloque actual:

```php
if ($method==='GET' && $resource==='export') {
```

Dentro del bloque, cambiar **solo** los casos `inventory` y `history`:

```php
if ($type === 'inventory') {
    if (!$isAdmin) fail('No tiene permiso para exportar inventario.', 403);
    require_once dirname(__DIR__) . '/private/export_excel.php';
    gs_export_excel('inventory', rows_lockers($db));
}
if ($type === 'history') {
    if (!$isAdmin) fail('No tiene permiso para exportar historial.', 403);
    $total = (int) $db->query('SELECT COUNT(*) FROM movements')->fetchColumn();
    if ($total > 10000) fail('La bitácora supera 10000 movimientos. Utilice exportaciones por periodos.', 413);
    require_once dirname(__DIR__) . '/private/export_excel.php';
    gs_export_excel('history', rows_movements($db, null));
}
```

**No tocar** el caso `backup` (JSON) ni las funciones `rows_lockers` y `rows_movements` actuales. Una vez constatado que no existen otros usos, retirar únicamente la función obsoleta `csv_output()`.

## Integración dirigida en `public/assets/js/app.js`

Mantener las acciones `exportInventory` y `exportHistory`, y `exportData(type)` sin cambiar la ruta `api.php?resource=export&type=...`.

Solo modificar textos:
- `Descargar CSV` -> `Exportar Excel`.
- La nota `La exportación CSV incluye hasta 50 000 registros...` -> `La exportación Excel incluye los registros actuales; si el historial supera 10 000 movimientos, deberá exportarse por periodos.`
- Si existe un texto `Exportar historial`, opcionalmente usar `Exportar Excel` en la Bitácora.

## Estructura

```text
GRAND-SIRENIS-LOCKER-APP/
├── private/
│   ├── export_excel.php
│   ├── templates/
│   │   ├── gestion_lockers.xlsx
│   │   └── bitacora_movimientos.xlsx
│   └── runtime/            # temporales seguros, no públicos
├── vendor/                 # PhpSpreadsheet fuera del directorio público
├── public/
│   ├── api.php
│   └── assets/js/app.js
```

## Hojas reproducidas

**Gestión:** `Resumen ejecutivo`, `Inventario`, `Trazabilidad`, `Por bloque`, `Ficha técnica`.

**Movimientos:** `Resumen ejecutivo`, `Bitácora`, `Actividad diaria`, `Ficha técnica`.

Se respetan los colores navy/dorado, las tablas filtrables, el orden de las columnas, los gráficos, los estilos, la clasificación de confidencialidad y los encabezados de las plantillas que ya aprobaste.

## Aceptación obligatoria

1. `php -l private/export_excel.php`, `php -l public/api.php`.
2. Las descargas deben ser archivos `.xlsx` válidos: Chrome, Excel y LibreOffice deben abrirlos sin reparación.
3. Con datos de prueba: **156** filas en Inventario (no 156 fijas), **19** filas en Bitácora (no 19 fijas): probar también 0, 1, 180 lockers; 0, 1, 30 movimientos y 14 bloques.
4. Verificar valores, fórmulas, tablas/filtros, fechas reales y gráficos vinculados a los nuevos rangos.
5. Usuario administrador exporta; operador sin autorización recibe 403.
6. Confirmar que un nombre `=HYPERLINK(...)` se escribe como **texto** y no como fórmula.
7. Confirmar que ningún archivo de exportación o plantilla con información privada queda accesible desde URL o en caché público.
8. No cambiar otras operaciones del Dashboard, API, base de datos o backup JSON.

**Nota:** el código se entregó con PHP lint aprobado, pero las pruebas reales de integración Excel + MariaDB + Hostinger tienen que ejecutarse en tu entorno con las extensiones PHP y Composer disponibles.
