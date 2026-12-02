# Grand Sirenis Locker App

Aplicación local, ligera y segura para gestionar lockers de colaboradores de hotel: dashboard operativo, inventario (156 lockers), asignación/liberación/traslado, colaboradores, bitácora, incidencias, salida de personal, actas de asignación y exportaciones. Funciona con PHP + MariaDB/MySQL, frontend vanilla y PWA instalable.

<p align="center">
  <img src="public/assets/image/grand-sirenis-locker-app-logo-white.png" alt="Grand Sirenis Locker App" width="200">
</p>

<p align="center">
  <img src="public/assets/image/grand-sirenis-locker-app-hero-page.png" alt="Pantalla hero" width="32%">
  <img src="public/assets/image/grand-sirenis-locker-app-login-page.png" alt="Pantalla login" width="32%">
  <img src="public/assets/image/grand-sirenis-locker-app-dashboard.png" alt="Pantalla dashboard" width="32%">
</p>

## 1. Descripción

Grand Sirenis Locker App centraliza la operación administrativa de casilleros. Permite consultar ocupación, gestionar asignaciones, registrar movimientos con auditoría, atender lockers que requieren intervención y generar actas/exportaciones para uso operativo. Está pensada para ejecución local o intranet privada (XAMPP/servidor interno), no para exposición pública directa.

## 2. Tecnologías

| Capa | Tecnología | Versión / nota verificable |
|---|---|---|
| Backend | PHP 8.2, PDO `pdo_mysql` | `composer.json` requiere PHP implícito por entorno; proyecto probado en PHP 8.2.12 |
| Base de datos | MariaDB / MySQL, InnoDB, utf8mb4 | MariaDB 10.4.32 en entorno local; compatible MySQL 8+ |
| Frontend | HTML5, CSS3, JavaScript vanilla | Sin frameworks frontend |
| PWA | Manifest + Service Worker | `public/manifest.webmanifest`, `public/sw.js` |
| Exportación Excel | PhpSpreadsheet | `composer.json`: `phpoffice/phpspreadsheet:^5.12` |
| Pruebas E2E | Playwright | `package.json`: `@playwright/test:^1.65.1` |
| Iconos / tipografía | Lucide sprite local, Roboto WOFF2 local | `public/assets/icons/`, `public/assets/fonts/` |

## 3. Arquitectura

```text
Grand-Sirenis-Locker-app/
  public/                  # DocumentRoot: UI, API, PWA, assets
    api.php                # Endpoint JSON/descargas (CSRF, auth, acciones)
    index.php              # Dashboard SPA ligera por hash
    login.php/register.php/logout.php
    assets/                # css/, js/, icons/, fonts/, image/
    sw.js, manifest.webmanifest, offline.html
  private/                 # Fuera de public: config, bootstrap, export, templates
    bootstrap.php          # PDO, sesión, CSRF, auth, helpers
    export_excel.php       # Generación XLSX desde plantillas
    templates/             # Plantillas XLSX privadas
  db/
    schema.sql             # Esquema base
    seed.sql               # 156 lockers (solo instalación nueva)
    migrations/            # 001-009 migraciones incrementales
  docs/                    # Arquitectura, DB, deploy, decisiones, memorias AI
  scripts/                 # Backup, setup test DB, E2E, empaquetado, utilidades
  tests/e2e/               # Playwright specs
```

Responsabilidades: `public/` expone UI/API; `private/` concentra lógica sensible y configuración; `db/` define esquema/migraciones; `scripts/` automatiza tareas locales/operativas.

## 4. Funcionalidades implementadas

| Módulo | Funcionalidad real |
|---|---|
| Dashboard | KPIs accionables (Total, Asignados, Disponibles, Ocupación, Requieren atención, Movimientos), gráficas de ocupación/actividad/bloques, acciones rápidas. |
| Gestión de lockers | Inventario 156 lockers, filtros por bloque/estado/búsqueda, paginación, detalle, asignar/liberar/trasladar/editar/estado físico/reconciliar. |
| Requieren atención | Vista dentro de Gestión de lockers para estados `Sin llave`, `Dañado`, `Bloqueado`, `Revisión`; contador, resumen por condición, filtros y acción “Gestionar”. |
| Historial por locker | Pestaña “Historial del locker” en detalle: movimientos paginados (`Cargar más`), incluye traslados origen/destino, sin PII/snapshots. |
| Colaboradores | Vista de lockers asignados con búsqueda por colaborador/departamento/supervisor. |
| Movimientos | Bitácora cronológica con búsqueda, paginación/carga incremental y exportación XLSX admin. |
| Incidencias | Detección de inconsistencias y flujo de verificación/reconciliación. |
| Salida de personal | Búsqueda de colaborador y liberación de lockers asociados; disponible para admin o usuario con permiso `offboarding.manage`. |
| Certificados | Acta de asignación al asignar; reimpresión de acta para locker asignado (admin) usando la plantilla existente `public/assets/certificate.html`. |
| Exportaciones | XLSX inventario e historial (admin, historial máx. 10000 filas por solicitud); exportación operativa JSON (admin, sin PII sensible/documento/teléfono/snapshots; no sustituye respaldo completo de MariaDB). |
| Configuración / Perfil / PWA | Preferencias locales, perfil/contraseña, instalación PWA, caché de assets estáticos, offline para shell estático. |

> **Nota respaldos:** la exportación operativa JSON es para consulta/operación y no reemplaza respaldos completos. Los respaldos completos de MariaDB se realizan con scripts SQL cifrados (`scripts/backup-database.ps1` / `restore-database.ps1`).

## 5. Roles y permisos

| Capacidad | Administrador | Operador |
|---|---:|---:|
| Ver dashboard/inventario/movimientos/incidencias | Sí | Sí |
| Asignar/liberar/trasladar/editar/reconciliar/cambiar estado | Sí | Sí |
| Salida de personal | Sí | Solo si `offboarding_manage=1` en BD |
| Crear usuarios | Sí | No |
| Exportar inventario/historial XLSX | Sí | No |
| Exportar JSON operativo | Sí | No |
| Generar/reimprimir acta de asignación | Sí | No |

La autorización se valida en PHP; la UI oculta acciones, pero no es la fuente de seguridad.

## 6. Seguridad

- **Autenticación:** sesiones PHP, `password_hash`/`password_verify`, regeneración de sesión, cookies `HttpOnly`, `SameSite=Lax`, `Secure` cuando HTTPS. Cierre por inactividad de 30 min y límite absoluto de 12 h; contraseñas de 12 a 128 caracteres.
- **CSRF:** token en formularios y cabecera `X-CSRF-Token` para operaciones API.
- **Autorización:** checks de rol/permiso en backend (`is_admin()`, `can_manage_offboarding()`).
- **SQL seguro:** PDO con consultas preparadas y `EMULATE_PREPARES=false`.
- **Cabeceras:** CSP, `X-Content-Type-Options`, `X-Frame-Options: DENY`, `Referrer-Policy`, `Permissions-Policy`, `Cache-Control: no-store`.
- **PII:** documentos/teléfonos no se exponen en URLs públicas; acta se genera con datos de asignación autorizada; exportaciones sensibles limitadas a admin.
- **Auditoría:** tabla `movements` con actor, detalle y snapshots before/after; triggers de inmutabilidad según migraciones.

## 7. Instalación local

### Requisitos
- PHP 8.2+ con `pdo_mysql`, `mbstring`, `json`, `zip`.
- MariaDB 10.4+ / MySQL 8+.
- Composer (para PhpSpreadsheet).
- Node.js/npm solo si ejecutarás pruebas E2E o scripts de iconos.

### Pasos
1. Clonar repo y ubicar `public/` como DocumentRoot o usar servidor PHP integrado.
2. Instalar dependencias PHP:
   ```powershell
   composer install
   ```
3. Copiar `.env.example` a `.env` y configurar `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`, `TIME_ZONE`.
4. Crear BD e importar esquema:
   ```sql
   -- instalación nueva
   SOURCE db/schema.sql;
   SOURCE db/seed.sql; -- solo instalación nueva, 156 lockers
   ```
5. Iniciar servidor local:
   ```powershell
   .\iniciar-servidor.bat
   # o
   php -S 127.0.0.1:8000 -t public
   ```
6. Abrir `http://127.0.0.1:8000/register.php` desde localhost para crear el primer administrador (solo cuando no hay usuarios). Luego usar `login.php`.

## 8. Base de datos

- **Esquema base:** `db/schema.sql`.
- **Seed:** `db/seed.sql` contiene 156 lockers; usar solo en instalación nueva.
- **Migraciones:** `db/migrations/001_roles_usuarios.sql` a `009_users_offboarding_permission.sql`. Aplicar en orden en instalaciones existentes.
- **Precaución:** no ejecutar `seed.sql` sobre una BD con datos reales. Hacer respaldo antes de migrar.

Backup local cifrado (AES-256-CBC, clave `BACKUP_ENC_PWD`, sin contraseñas en la línea de comandos):
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/backup-database.ps1
```

`scripts/restore-database.ps1` valida la clave y el archivo `.sql.enc` antes de restaurar. Los respaldos SQL antiguos sin cifrar pueden aislarse fuera del repositorio con `scripts/quarantine-plaintext-backups.ps1`.

## 9. PWA

- Instalable mediante `manifest.webmanifest` e iconos en `public/icons/`.
- Service Worker (`public/sw.js`) cachea shell/assets estáticos; rutas dinámicas/API se manejan con red y no se exponen como datos offline.
- `offline.html` cubre navegación sin conexión para shell.
- Tras cambios de PWA, puede requerirse recarga/actualización del Service Worker.

## 10. Pruebas

Comandos disponibles (ejecutar según entorno):

```powershell
npm run test:static
npm run test:e2e:isolated
php -l public/api.php
node --check public/assets/js/app.js
```

`test:e2e:isolated` usa base aislada mediante `scripts/setup-test-db.ps1` y `scripts/run-e2e.ps1`; requiere MySQL local y recrea únicamente bases cuyo nombre termina en `_test`/`_e2e`. `package:production` genera el paquete de despliegue excluyendo respaldos, entornos, pruebas y archivos temporales. Los resultados dependen del entorno local y deben verificarse antes de desplegar.
