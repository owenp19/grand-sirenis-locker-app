-- Migración 008: revocación de sesiones mediante versión por usuario.
-- Grand Sirenis Locker App · instalaciones existentes.
-- Idempotente y compatible con MySQL 8 / MariaDB 10.4+: comprueba INFORMATION_SCHEMA
-- antes del ALTER. Se ejecuta sobre la base ya seleccionada. No modifica datos de usuarios.

SET @db = DATABASE();

SET @has_version = (
    SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'users' AND COLUMN_NAME = 'session_version'
);
SET @sql = IF(@has_version = 0,
    'ALTER TABLE users ADD COLUMN session_version INT UNSIGNED NOT NULL DEFAULT 1 AFTER active',
    'SELECT 1');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
