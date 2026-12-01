# Contexto del proyecto — Grand Sirenis Locker App

## Nombre y propósito
Nombre oficial: **Grand Sirenis Locker App**. El README se denomina "Grand Sirenis Locker App · PWA local para gestionar lockers del hotel". Es una aplicación local de escritorio (PWA instalable) para administrar los lockers (casilleros) de los colaboradores de un hotel.

## Dominio
Sector hospitalidad / hoteles. El sistema gestiona el inventario de lockers, quién tiene asignado cada uno, departamento, jefe inmediato, estado del locker, fechas de entrega y una bitácora de todos los movimientos con el responsable de la sesión.

## Alcance funcional (según código real)
- Autenticación: login, registro restringido (primera cuenta solo desde `localhost`; cuentas posteriores solo por administrador), logout con CSRF.
- Dashboard: KPIs/actividad agregados desde MySQL; acciones rápidas; no carga bitácora completa al navegador.
- Inventario: tabla de lockers con filtros por estado, bloque y búsqueda; paginación (16 por página).
- Colaboradores: titulares asignados con departamento, jefe y locker.
- Movimientos: bitácora con fecha, acción, locker y responsable; carga paginada bajo demanda. Exportación historial XLSX solo admin, máx. 10000 filas por solicitud.
- Incidencias: detección automática de inconsistencias y reconciliación.
- Operaciones sobre lockers: asignar, liberar, trasladar, cambiar estado físico, editar asignación, validar/reconciliar. Cada operación usa transacción MySQL y registra movimiento con snapshots JSON sanitizados (`before`/`after`, allowlist).
- Salida de personal: búsqueda por titular y liberación controlada; acceso admin o usuario con `offboarding.manage` activo en MySQL (fail-closed).
- Exportación: inventario XLSX e historial XLSX (admin, historial máx. 10000 filas por solicitud) y exportación operativa JSON (admin, sin PII sensible/snapshots, truncamiento documentado; no sustituye respaldo completo MariaDB).
- PWA: manifiesto, service worker con caché solo de assets estáticos, página offline. No cachea API ni datos privados; no hay sincronización offline.

## Limitaciones
- Entorno local privado; no para publicación abierta en internet.
- El bloqueo de lockers es administrativo, no controla cerraduras físicas.
- No hay base de datos offline paralela; se requiere PHP y MySQL activos.
- No se inventan movimientos históricos previos al sistema.
- 156 lockers originales importados de un Excel (archivo `db/seed.sql`, valores en hexadecimal `CONVERT(0x...)`).

## Roles de usuario
- `administrador`: crea cuentas y administra lockers.
- `operador`: administra lockers, consulta gráficos y movimientos; no crea cuentas.

## Design System (Fase 5.1)
- Tipografía Roboto variable autoalojada y tokens CSS centralizados en `public/assets/css/theme.css`.
- Componentes globales normalizados en `public/assets/css/components.css` (botones, inputs, tablas, tarjetas, modales, badges, alertas, estados vacíos, skeletons).
- Iconos Lucide (ISC) en un sprite local generado con `npm run icons:build`.
- Licencias y procedencia en `docs/ASSET_LICENSES.md`.

## Datos sensibles
- `private/config.php` ya **no contiene credenciales**: lee `.env` o variables de entorno. `.env` no se versiona y `.env.example` solo tiene placeholders.
- La aplicación usa el usuario de privilegios mínimos `owenpusey` (solo `SELECT/INSERT/UPDATE/DELETE` sobre `sirenis_locker_db`), nunca `root`.
