# offboarding.md — Memoria de pantalla

## 1. Objetivo

Pantalla "Salida de personal" administrativa que permite registrar la liberación de lockers de colaboradores que ya no trabajan en el hotel. El módulo busca al colaborador, muestra sus lockers asignados y permite al administrador seleccionar cuáles liberar, generando un historial auditoría.

## 2. Archivos principales

- `public/index.php` — incluye el botón "Salida de personal" en la sidebar (solo administradores) y la inclusión de `app.js`
- `public/assets/js/app.js` — vista `offboardingView()`, enrutado `PAGES.offboarding`, manejadores de eventos para búsqueda, preview y procesamiento
- `public/assets/css/app.css` — estilos de la pantalla offboarding (reutiliza tokens `--d-surface`, `--d-gold-soft`, `--color-primary`)
- `public/api.php` — endpoints `resource=offboarding&action=search`, `getLockers`, `process` (POST) con validación administrativa, transacciones SQL y `SELECT FOR UPDATE`
- `private/bootstrap.php` — helpers de autorización `is_admin()`, `require_login()`, `csrf_token()`, sin cambios
- `db/schema.sql` — estructura de tablas `users`, `lockers`, `movements`, sin cambios

## 3. Flujo actual (código)

- Acceso: admin o usuario con `offboarding.manage` activo en MySQL (`can_manage_offboarding()`, fail-closed). Sidebar expone `canOffboarding`.
- `GET api.php?resource=offboarding&action=search|getLockers`: requiere permiso; búsqueda en `lockers` agrupada por titular/departamento/documento con normalización; `getLockers` filtra por esos campos; documento solo hint enmascarado.
- `POST api.php?resource=offboarding&action=process`: JSON + CSRF + permiso; revalida en `process_offboarding()`. Transacción, `SELECT FOR UPDATE`, verifica titular/departamento/documento/estado, limpia campos de asignación, conserva `previous_owner` e historial; snapshots sanitizados. Sin DELETE en movimientos.

### 3.2 Previsualización

Al seleccionar un único colaborador:

- Se muestra el nombre completo y departamento.
- Se listan los lockers asignados a esa persona con su estado actual (Asignado, Ocupado, etc.).
- Se muestra el contador de lockers a liberar.
- El botón "Confirmar liberación" se habilita solo cuando hay lockers seleccionados.

### 3.3 Confirmación y procesamiento

1. El admin revisa los lockers a liberar y hace clic en "Confirmar liberación".
2. El sistema vuelve a validar la sesión administrativa consultando MySQL directamente.
3. Se verifica que los lockers sigan asignados a la persona seleccionada.
4. Se inicia una transacción SQL con `SELECT FOR UPDATE` para bloquear los registros.
5. Para cada locker:
   - Se cambia el estado a `Disponible`.
   - Se limpian los campos: `person_name`, `department`, `supervisor`, `assigned_date`, `delivered_by`.
   - Se registra un movimiento en la tabla `movimientos` con acción `Liberación`, incluyendo:
     - Quién fue el titular antes.
     - Quién procesó la liberación (administrador).
     - Motivo de la salida y fecha.
     - Estado final del locker.
6. Se confirma la transacción. Si hay algún error, se hace rollback y no se aplican cambios parciales.

### 3.4 Informe final

Tras completar la operación, se muestra un informe en pantalla con:

- Nombre del colaborador.
- Fecha y hora de la liberación.
- Administrador que realizó la operación.
- Cantidad de lockers encontrados.
- Cantidad liberada.
- Cantidad que ya estaba disponible.
- Cantidad con errores (y el motivo).
- Identificadores de lockers procesados.
- Estado final de cada locker.

El informe final se muestra en pantalla y permite impresión mediante navegador (sin exportación CSV específica del módulo).

## 4. Seguridad implementada

- Permiso `can_manage_offboarding()` leído en MySQL por petición (admin por rol o `offboarding_manage=1`), fail-closed. `process_offboarding()` revalida.
- CSRF en mutaciones (`X-CSRF-Token`), PDO preparado, validación/normalización de entrada.
- `SELECT FOR UPDATE`, transacción, rollback ante error; sin DELETE en `movements`.
- Búsqueda por titular real en `lockers`; no libera por coincidencia parcial. Snapshots sanitizados por allowlist.

## 5. Estados visuales

- **Buscando**: Se muestra spinner o estado de carga mientras la API responde.
- **Colaborador encontrado**: Preview con datos del usuario y lockers.
- **Sin coincidencias**: Mensaje claro indicando que no hay registros con ese nombre.
- **Coincidencias ambiguas**: Lista para que el admin seleccione el correcto.
- **Confirmación pendiente**: El usuario revisa los lockers antes de confirmar.
- **Procesando**: Estado visual durante la transacción SQL.
- **Operación completada**: Informe visible con resumen y acciones de imprimir/exportar.
- **Operación fallida**: Mensaje de error con detalles de qué lockers no se procesaron y por qué.

## 6. Convenios de diseño

- Se reutiliza el tema global: `--d-surface` (fondo), `--d-gold-soft` (fondo suave para pasos), `--color-primary` (acentos).
- Se usa la fuente Roboto local y los iconos Lucide mediante sprite.
- Todos los mensajes de UI están en español.
- No se usan librerías externas ni CDN.
- La CSS usa variables CSS definidas en `theme.css` y `app.css`.

## 5. Pendientes / notas
- Mantener pruebas E2E aisladas para offboarding (homónimos, CSRF, rollback, permisos, sin DELETE movimientos).
- Secciones históricas antiguas depuradas; este archivo refleja estado actual del código.

## Permiso `offboarding.manage` (2026-11-29)
- `db/migrations/009_users_offboarding_permission.sql` añade `users.offboarding_manage TINYINT(1) DEFAULT 0` (idempotente; también en `schema.sql`). Los operadores existentes NO quedan autorizados por defecto; los administradores acceden por rol.
- `private/bootstrap.php::can_manage_offboarding()` consulta `role` + `offboarding_manage` en MySQL en cada petición (fail-closed). `public/api.php` la usa en `search`, `getLockers` y `process` (además de revalidar dentro de `process_offboarding()`); `bootstrap`/`profile` exponen `canOffboarding` y `index.php` oculta la nave si no hay permiso.
- `public/register.php`: casilla "Autorizar gestión de salida de personal" al crear usuarios y lista de usuarios para conceder/revocar; el actor se reverifica en MySQL, los administradores tienen acceso automático y un operador no puede autoconcederse (403). La bitácora registra el cambio de permiso con `error_log`.
- Verificado: administrador 200, operador autorizado 200 en los tres endpoints, operador sin permiso 403 (revocación inmediata sin cerrar sesión), autoconcesión bloqueada 403; Daniela Alvarez quedó autorizada.
## Actualización UI (2026-11-25)
- Nueva hoja offboarding.css cargada en index.php.
- Hero navy, stepper de 3 pasos, tarjetas con iconos y resumen de confirmación.
- Icono de sidebar cambiado de log-out a user.
- Sin cambios de lógica ni endpoints.
- Fase 14: acceso habilitado también para operadores creados por el administrador. Se eliminaron los
  bloqueos de rol en `search`, `getLockers` y `process`; el botón de sidebar ya no depende de `$isAdmin`.
  **Sustituido el 2026-11-29 por el permiso `offboarding.manage` descrito abajo.**

## Corrección integral (2026-11-28) — prevalece sobre lo anterior
- La nota de Fase 14 quedó **obsoleta**: `search`/`getLockers` exigen `GET` + rol administrador; `process` exige `POST` + CSRF global + admin (revalidado en MySQL). Los operadores reciben 403 en la API.
- La búsqueda conserva IDs VARCHAR (`1-02`) y agrupa por nombre + departamento + documento; expone `document_hint` enmascarado. `getLockers` filtra por los tres campos para no mezclar homónimos.
- La vista en `app.js` permite seleccionar candidato, marcar lockers, indicar motivo/observaciones, confirmar y ver informe final (encontrados/liberados/no procesados/errores) con botón de impresión.
- `process_offboarding()` valida titular/departamento/documento bajo `SELECT FOR UPDATE`, limpia `person_name`, `document`, `phone`, `department`, `supervisor`, `condition_label`, `assigned_date` y `delivered_by`; conserva `previous_owner` y la bitácora, sin documento/teléfono en snapshots.
- Sin cambios en `users` ni en otros módulos. `php -l public/api.php` y `node --check public/assets/js/app.js`: OK.
