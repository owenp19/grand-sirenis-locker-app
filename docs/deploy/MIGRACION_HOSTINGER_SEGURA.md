# Migración segura a Hostinger — Grand Sirenis Locker App

## Alcance
Migrar `users`, `lockers`, `movements` conservando datos reales, hashes, roles, `session_version`, estados, historial, triggers, índices y FK. **No usar `db/seed.sql` en base migrada.**

## Reglas críticas
- No modificar/borrar/anonimizar/sobrescribir datos operativos.
- No ejecutar sobre base real sin autorización expresa.
- No imprimir/exportar datos personales ni contraseñas.
- Ventana de mantenimiento obligatoria antes del corte final: poner app en modo solo lectura/mantenimiento y bloquear escrituras.

## Prerrequisitos
- Acceso MySQL/MariaDB origen y destino (Hostinger hPanel crea la DB; usar su nombre exacto).
- `mysqldump`, `mysql`, `openssl` (XAMPP). `BACKUP_ENC_PWD` fuerte en entorno, no en Git.
- Respaldo previo cifrado y verificado. Espacio en disco suficiente.

## Compatibilidad Hostinger/MariaDB
- Esquema usa InnoDB, utf8mb4, JSON, triggers, FK: compatible con MariaDB 10.4+.
- Migraciones idempotentes en `db/migrations/001..009`; `schema.sql` no crea DB ni hace `USE`.
- Verificar versión con `SELECT VERSION();` y que `max_allowed_packet` soporte el dump.

## Procedimiento (primero sintético, luego real autorizado)

### A. Prueba sintética aislada (obligatoria)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/migrate-hostinger.ps1 -Action synthetic-test
```
Crea DBs `*_test`, genera backup cifrado GSLB, verifica HMAC, restaura, compara conteos/checksums/índices/triggers/FK, simula rollback y limpia DBs de prueba.

### B. Respaldo completo y consistente (origen)
```powershell
$env:BACKUP_ENC_PWD='CLAVE_FUERTE_SEPARADA'
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/migrate-hostinger.ps1 -Action backup -SourceDb sirenis_locker_db
```
Genera `.sql.enc` cifrado autenticado (AES-256-CBC + PBKDF2-HMAC-SHA256, formato GSLB) en `storage/backups/dev|prod`.

### C. Verificar integridad del respaldo (antes de migrar)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/migrate-hostinger.ps1 -Action verify-backup -BackupFile storage\backups\...\archivo.sql.enc
```
Falla si HMAC/contraseña/formato son inválidos. No restaura datos.

### D. Preparar destino Hostinger
1. Crear DB y usuario mínimo en hPanel; anotar nombre real exacto.
2. Importar `db/schema.sql` en la DB vacía creada por hPanel, luego migraciones `001..009` en orden **solo si** se parte de esquema base; para migración por dump completo, restaurar el `.enc` directamente en DB vacía.
3. No ejecutar `db/seed.sql`. No crear admin si ya existe en dump.

### E. Ventana de mantenimiento y corte
1. Anunciar mantenimiento; bloquear acceso/escritura (detener app o modo mantenimiento).
2. Tomar backup final cifrado del origen.
3. Verificar HMAC del backup final.
4. Restaurar en destino Hostinger:
```powershell
# Requiere autorización expresa para destinos no *_test/*_e2e/*_migration/*_staging
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/migrate-hostinger.ps1 -Action restore -TargetDb NOMBRE_REAL_HOSTINGER -BackupFile ...sql.enc -AllowRealMigration
```

### F. Verificación post-migración
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/migrate-hostinger.ps1 -Action verify -SourceDb sirenis_locker_db -TargetDb NOMBRE_REAL_HOSTINGER
```
Comprueba: conteos users/lockers/movements, checksums agregados, distribución de estados, coherencia asignados, FK movimientos->users, triggers, índices, ausencia de huérfanos. No expone PII.

### G. Smoke test controlado
- Login con usuario existente en entorno de pruebas/staging conectado a destino restaurado.
- Confirmar conteos y acceso; no resetear contraseñas.

## Rollback
1. Mantener backup pre-migración del destino Hostinger (si tenía datos) y backup final del origen.
2. Si falla restore/verificación/corte:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/migrate-hostinger.ps1 -Action rollback -TargetDb NOMBRE_REAL_HOSTINGER -BackupFile <backup_pre_migracion_destino.sql.enc> -AllowRealMigration
```
3. Reapuntar app al origen anterior; solo salir de mantenimiento tras verificación.

## Entregables
- `scripts/backup-database.ps1` (cifrado autenticado GSLB).
- `scripts/restore-database.ps1` (verifica HMAC antes de descifrar).
- `scripts/verify-migration.ps1` (comparación origen/destino sin PII).
- `scripts/migrate-hostinger.ps1` (backup/verify/restore/verify/rollback/synthetic-test).