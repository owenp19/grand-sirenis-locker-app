-- Migración 008: revocación de sesiones mediante versión por usuario
-- Grand Sirenis Locker App · instalaciones existentes
-- Al incrementar session_version, las sesiones con la versión anterior dejan de ser válidas.
ALTER TABLE users ADD COLUMN session_version INT UNSIGNED NOT NULL DEFAULT 1 AFTER active;
