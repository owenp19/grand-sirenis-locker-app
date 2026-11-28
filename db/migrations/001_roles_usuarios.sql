-- 001_roles_usuarios.sql
-- Solo para instalaciones que ya tenían la tabla users creada antes de login/register.
-- No borra usuarios, contraseñas, lockers ni movimientos.
-- Idempotente: comprueba INFORMATION_SCHEMA antes de ALTER (MySQL 8 / MariaDB 10.4+).
-- La base ya está seleccionada en la conexión (hPanel/phpMyAdmin o mysql -D).

SET @db = DATABASE();

SET @has_role = (
    SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = @db AND TABLE_NAME = 'users' AND COLUMN_NAME = 'role'
);
SET @sql = IF(@has_role = 0,
    'ALTER TABLE users ADD COLUMN role ENUM(''administrador'', ''operador'') NOT NULL DEFAULT ''administrador'' AFTER password_hash',
    'SELECT 1');
PREPARE stmt FROM @sql;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;
