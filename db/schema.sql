-- Grand Sirenis Locker App · Esquema real de base de datos
-- Motor verificado: MariaDB 10.4.32 (compatible con MySQL 8.0.16+)
-- Generado desde SHOW CREATE TABLE de la base local. Sin registros ni datos personales.
--
-- Uso:
--   1. Crear y seleccionar la base vacía (el nombre lo define quien instala).
--   2. Importar este archivo:  mysql -h 127.0.0.1 -u USUARIO -p NOMBRE_BASE < schema.sql
--   3. Aplicar las migraciones de endurecimiento indicadas en docs/deploy.md.
--
-- No contiene CREATE DATABASE ni USE. No elimina ni sobrescribe datos existentes.
-- Orden de creación: users -> lockers -> movements (por la clave foránea).

SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS users (
  id INT UNSIGNED NOT NULL AUTO_INCREMENT,
  username VARCHAR(60) NOT NULL,
  display_name VARCHAR(120) NOT NULL,
  password_hash VARCHAR(255) NOT NULL,
  role ENUM('administrador','operador') NOT NULL DEFAULT 'operador',
  active TINYINT(1) UNSIGNED NOT NULL DEFAULT 1,
  session_version INT UNSIGNED NOT NULL DEFAULT 1,
  offboarding_manage TINYINT(1) UNSIGNED NOT NULL DEFAULT 0,
  last_login_at DATETIME NULL,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY username (username)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS lockers (
  id VARCHAR(12) NOT NULL,
  block_no SMALLINT UNSIGNED NOT NULL,
  locker_no SMALLINT UNSIGNED NOT NULL,
  status ENUM('Disponible','Asignado','Sin llave','Dañado','Bloqueado','Ocupado','Revisión') NOT NULL,
  person_name VARCHAR(160) NULL,
  document VARCHAR(30) NULL,
  phone VARCHAR(30) NULL,
  department VARCHAR(120) NULL,
  supervisor VARCHAR(160) NULL,
  condition_label VARCHAR(120) NULL,
  assigned_date DATE NULL,
  source_date_raw VARCHAR(100) NULL,
  date_invalid TINYINT(1) NOT NULL DEFAULT 0,
  delivered_by VARCHAR(160) NULL,
  change_from VARCHAR(30) NULL,
  change_to VARCHAR(30) NULL,
  previous_owner VARCHAR(160) NULL,
  reason TEXT NULL,
  original_status VARCHAR(120) NULL,
  source_row INT UNSIGNED NULL,
  updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uk_block_locker (block_no, locker_no),
  KEY idx_status (status),
  KEY idx_block (block_no),
  KEY idx_person (person_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS movements (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  action_name VARCHAR(40) NOT NULL,
  locker_id VARCHAR(50) NOT NULL,
  person_name VARCHAR(160) NULL,
  actor_id INT UNSIGNED NOT NULL,
  actor_name VARCHAR(120) NOT NULL,
  detail TEXT NOT NULL,
  snapshot_before LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL CHECK (json_valid(snapshot_before)),
  snapshot_after LONGTEXT CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL CHECK (json_valid(snapshot_after)),
  created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_created (created_at),
  KEY idx_locker (locker_id),
  KEY idx_movements_person (person_name),
  KEY fk_movements_user (actor_id),
  CONSTRAINT fk_movements_user FOREIGN KEY (actor_id) REFERENCES users (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Nota: `locker_id` es texto libre a propósito (un traslado guarda "origen → destino"),
-- por eso no tiene clave foránea a lockers(id). Es el diseño real de la aplicación.
