# Memoria - API release

## Alcance
- `public/api.php` rama `release` en `do_action()`.

## Corrección 2026-11-29
- Se agregó limpieza de `document=NULL, phone=NULL` al `UPDATE` de `release`.
- Mantiene: `status` por outcome permitido, `previous_owner`, limpieza de datos de asignación, `reason` con fecha/notas, `change_from/to NULL`, `date_invalid=0`, transacción y `save_movement`.

## Verificación
- `php -l public/api.php` OK.
- Integración real (servidor PHP 127.0.0.1:8012, login real, DB real): asignar locker ficticio con document/phone, liberar -> estado Disponible y `document/phone/person_name/department/supervisor/condition_label/assigned_date/delivered_by` NULL; movimiento `Liberación` conservado.
- Rollback: trigger BEFORE INSERT en `movements` forzó fallo con marcador `ROLLBACK_MARKER`; API respondió 503 y locker permaneció Asignado con datos intactos.

## Diagnóstico residual (solo lectura, sin ejecutar corrección)
- Consulta detectó 3 lockers no asignados con datos residuales antiguos: `1-01` (document/phone), `2-12` (delivered_by), `9-04` (person_name/department). Requiere autorización para corrección separada.