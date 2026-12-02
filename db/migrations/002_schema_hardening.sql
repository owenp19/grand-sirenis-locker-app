-- 002_schema_hardening.sql
-- Endurecimiento del esquema de Grand Sirenis Locker App.
-- Añade unicidad lógica de locker (bloque + número) e índice de búsqueda
-- de movimientos por persona. No borra datos ni recrea tablas.
--
-- Uso: instalar/actualizar sobre una base existente ya seleccionada.
-- Idempotente y compatible con MySQL 8 y MariaDB 10.4+: comprueba
-- INFORMATION_SCHEMA antes de cada ALTER (ADD INDEX IF NOT EXISTS no existe
-- en MySQL 8).
-- Antes de ejecutar sobre datos reales: crear respaldo (scripts/backup-database.ps1).

-- La base ya está seleccionada en la conexión (hPanel/phpMyAdmin o mysql -D).

SET @db = DATABASE();

-- Evita dos lockers con el mismo bloque y número.
SET @has_uk_block_locker = (
    SELECT COUNT(*) FROM INFORMATION_SCHEMA.STATISTICS
    WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'lockers' AND INDEX_NAME = 'uk_block_locker'
);
SET @sql = IF(@has_uk_block_locker = 0,
    'ALTER TABLE lockers ADD UNIQUE INDEX uk_block_locker (block_no, locker_no)',
    'SELECT 1');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

-- Acelera la búsqueda de movimientos por colaborador.
SET @has_idx_movements_person = (
    SELECT COUNT(*) FROM INFORMATION_SCHEMA.STATISTICS
    WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'movements' AND INDEX_NAME = 'idx_movements_person'
);
SET @sql = IF(@has_idx_movements_person = 0,
    'ALTER TABLE movements ADD INDEX idx_movements_person (person_name)',
    'SELECT 1');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
