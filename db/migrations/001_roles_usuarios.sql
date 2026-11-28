-- Solo para instalaciones que ya tenían la tabla users creada antes de login/register.
-- No borra usuarios, contraseñas, lockers ni movimientos.
-- Ejecutar UNA VEZ sobre la base ya seleccionada desde phpMyAdmin.
-- La base ya está seleccionada en la conexión (hPanel/phpMyAdmin o mysql -D).
ALTER TABLE users
  ADD COLUMN role ENUM('administrador', 'operador') NOT NULL DEFAULT 'administrador' AFTER password_hash;
