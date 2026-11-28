-- Migración 007: campos documento y teléfono en lockers para el acta de asignación.
-- Grand Sirenis San Andrés · Acta oficial de asignación de lockers.
-- Idempotente y compatible con MySQL 8 / MariaDB 10.4+: comprueba INFORMATION_SCHEMA
-- antes de cada ALTER. Se ejecuta sobre la base ya seleccionada (hPanel/phpMyAdmin/CLI -D).
-- No elimina ni modifica datos existentes.

SET @db = DATABASE();

SET @has_document = (
    SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'lockers' AND COLUMN_NAME = 'document'
);
SET @sql = IF(@has_document = 0,
    'ALTER TABLE lockers ADD COLUMN document VARCHAR(30) NULL AFTER person_name',
    'SELECT 1');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

SET @has_phone = (
    SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'lockers' AND COLUMN_NAME = 'phone'
);
SET @sql = IF(@has_phone = 0,
    'ALTER TABLE lockers ADD COLUMN phone VARCHAR(30) NULL AFTER document',
    'SELECT 1');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
