# security-bitacora.md — Memoria de seguridad (bitácora/snapshots)

## Objetivo
Evitar fuga de PII en `movements.snapshot_before/snapshot_after`.

## Cambios aplicados (2026-11-30)
- `public/api.php`: `sanitize_snapshot()` usa **lista permitida** recursiva (auditoría): `id, block_no, locker_no, status, person_name, department, condition_label, assigned_date, previous_owner, reason, change_from, change_to, original_status, source, target`. Excluye `document, phone, supervisor, delivered_by` y cualquier otro no necesario; aplica a `source/target` en traslados. `save_movement()` sanitiza antes de `json_encode`; sin cambios en datos reales de lockers, operaciones/transacciones ni triggers.
- Operaciones cubiertas: asignación, edición, liberación, traslado, estado físico, validación/reconcile y offboarding (usan `save_movement()`).

## Inspección histórica (solo lectura, 2026-11-30)
- `movements`: total=19; snapshots con claves `document`/`phone`: 19 (before=19, after=19). Solo cantidades, sin valores personales.
- **No se modificó/eliminó historial ni triggers.** Requiere autorización expresa para tratamiento.

## Procedimiento de tratamiento histórico (revisión/autorización)
1. Autorización formal, ventana de mantenimiento, backup completo + prueba de restauración.
2. Con DBA, plan controlado para triggers de inmutabilidad (`trg_movements_block_*`): deshabilitar/recrear solo durante job autorizado.
3. Script revisado transaccional por lotes: leer `id,snapshot_before,snapshot_after`, decodificar JSON, aplicar allowlist recursiva (sin `document/phone/supervisor/delivered_by`/secretos), actualizar solo filas afectadas; registrar solo conteos/IDs, nunca valores.
4. Validación: reescaneo claves PII/prohibidas = 0, conteos conciliados, triggers recreados/activos, evidencia documentada. No ejecutar migración destructiva sin autorización.

## Procedimiento seguro de tratamiento histórico (requiere autorización expresa)
1. Autorización formal + ventana de mantenimiento; backup completo de BD y verificación de restauración.
2. Confirmar triggers de inmutabilidad (`trg_movements_block_*`); plan autorizado para deshabilitar/recrear solo durante el job, con DBA.
3. Script transaccional/revisado: por lote, leer `id,snapshot_before,snapshot_after`, decodificar JSON, eliminar recursivamente claves PII/secretos, actualizar solo filas afectadas, registrar conteos (sin valores).
4. Validación post: reescaneo de claves PII = 0; auditoría de conteos; recrear/validar triggers; documentar evidencia. No ejecutar sin autorización expresa.