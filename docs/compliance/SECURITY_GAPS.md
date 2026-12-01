# SECURITY_GAPS — Brechas técnicas (estado contrastado con código)

**Estado:** revisión documental contrastada con código actual; no pruebas de producción ni dictamen legal.

| ID | Hallazgo | Evidencia actual | Severidad | Estado |
|---|---|---|---|---|
| S-01 | Exportaciones inventario/historial/JSON sin rol | `api.php` exige admin en `inventory`, `history`, `backup` | ALTO | **Resuelto en código** (mantener control admin-only) |
| S-02 | Offboarding usaba `execute()->fetchAll()` | `process_offboarding()` usa `prepare/execute/fetchAll` sobre statement; transacción + `FOR UPDATE` | ALTO | **Resuelto en código** |
| S-03 | Offboarding leía `$_POST['action']` con cuerpo JSON | API enruta por `$body['action']` y valida JSON/CSRF | ALTO | **Resuelto en código** |
| S-04 | Búsqueda offboarding consultaba `users` admin | Busca titulares en `lockers`, normaliza y agrupa; no libera por coincidencia parcial | ALTO | **Resuelto en código** |
| S-05 | Offboarding validaba rol por sesión | Usa `can_manage_offboarding()` (MySQL, fail-closed) y revalida en proceso | MEDIO | **Resuelto en código** |
| S-06 | Motivo interpolaba `$notes` literal | `process_offboarding()` concatena notas correctamente | MEDIO | **Resuelto en código** |
| S-07 | Sin auditoría de exportaciones | No se registra evento de exportación en `movements`/bitácora dedicada | MEDIO | **Pendiente** |
| S-08 | Limitador login fail-open en archivo local | `throttle_mutate()`/`login_throttle_*` en `bootstrap.php` son fail-closed (503 si no puede leer/escribir/bloquear) | MEDIO | **Resuelto en código** (verificar permisos `private/runtime` en despliegue) |
| S-09 | Sin rate limit en endpoints API sensibles | No hay throttle general en `api.php` | MEDIO | **Pendiente** |
| S-10 | `Secure`/HSTS dependen de detección HTTPS | `bootstrap.php` usa `$_SERVER['HTTPS']`; detrás de proxy requiere configuración confiable | MEDIO | **Pendiente de verificación despliegue** |
| S-11 | Registro inicial depende de `REMOTE_ADDR` local | `is_loopback_request()`/registro; con proxy puede requerir ajuste | MEDIO | **Pendiente de verificación despliegue** |
| S-12 | Sin MFA/caducidad avanzada de contraseña | Política actual: longitud mínima; sin MFA | MEDIO | **Pendiente** |
| S-13 | ARCO/retención/borrado seguro no implementados | No hay flujo completo en app | ALTO legal/técnico | **Pendiente** |
| S-14 | Logs pueden contener detalle técnico | `error_log` usado; falta política formal de redacción/rotación | BAJO | **Pendiente** |
| S-15 | Hostinger/SSL/región/subprocesadores no verificados | Docs describen configuración deseada, no estado real | CRÍTICO si mal configurado | **Pendiente de verificación** |

## Controles existentes a conservar

- Consultas PDO preparadas, `EMULATE_PREPARES => false`, `password_hash`/`password_verify`.
- CSRF en formularios y `X-CSRF-Token` en API; regeneración de ID de sesión.
- Cabeceras CSP, `X-Content-Type-Options`, `X-Frame-Options: DENY`, `Referrer-Policy`, `Permissions-Policy`, HSTS condicionado a HTTPS.
- Service worker que no cachea respuestas de API ni páginas de autenticación.
- Borradores IndexedDB sin datos personales por diseño y borrado al cerrar sesión.
