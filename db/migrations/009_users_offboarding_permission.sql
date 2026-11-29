-- 009_users_offboarding_permission.sql
-- Permiso específico offboarding.manage: autoriza la salida de personal.
-- Idempotente y compatible con MySQL 8 / MariaDB 10.4+: comprueba INFORMATION_SCHEMA
-- antes de ALTER. Se ejecuta sobre la base ya seleccionada.
-- Por defecto nadie recibe el permiso: los operadores actuales NO quedan autorizados.
-- Los administradores se autorizan por rol, sin depender de esta columna.
-- No elimina ni modifica usuarios existentes.

SET @db = DATABASE();

SET @has_permission = (
    SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'users' AND COLUMN_NAME = 'offboarding_manage'
);
SET @sql = IF(@has_permission = 0,
    'ALTER TABLE users ADD COLUMN offboarding_manage TINYINT(1) UNSIGNED NOT NULL DEFAULT 0 AFTER session_version',
    'SELECT 1');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
