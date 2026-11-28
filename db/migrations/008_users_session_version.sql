-- Migración 008: estado activo y versión de sesión en users.
-- Grand Sirenis Locker App · instalaciones existentes.
-- Idempotente y compatible con MySQL 8 / MariaDB 10.4+: comprueba INFORMATION_SCHEMA
-- antes de cada ALTER. Se ejecuta sobre la base ya seleccionada. No modifica datos de usuarios.

SET @db = DATABASE();

SET @has_active = (
    SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'users' AND COLUMN_NAME = 'active'
);
SET @sql = IF(@has_active = 0,
    'ALTER TABLE users ADD COLUMN active TINYINT(1) UNSIGNED NOT NULL DEFAULT 1 AFTER role',
    'SELECT 1');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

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
