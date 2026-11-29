# Pruebas Playwright — Grand Sirenis Locker App

## Configuración
- Archivo: `tests/playwright.config.js`
- Navegador: Chrome o Edge instalado en Windows (vía `launchOptions.executablePath`).
- URL base: `PLAYWRIGHT_BASE_URL` (por defecto `http://127.0.0.1:8000`).
- Directorio de pruebas: `tests/e2e/` (`testDir: './e2e'`).
- Reportes: `playwright-report/`; artefactos: `tests/results/` (ignorados por Git).

## Pruebas implementadas
| Archivo | Cobertura |
|---|---|
| `tests/e2e/app.spec.js` | Registro inicial, dashboard, inventario, colaboradores, asignación UI, persistencia, concurrencia, liberación, traslado, estado físico, incidencias, movimientos, XSS, CSRF, rate limit, permisos, logout. |
| `tests/e2e/auth.spec.js` | Credenciales inválidas y redirección de ruta protegida. |
| `tests/e2e/identity-verify.spec.js` | Identidad visual/recursos estáticos. |

## Ejecución recomendada (base aislada sintética)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/run-e2e.ps1
```
El script:
1. Recrea `hotel_lockers_test` desde `db/schema.sql` + migraciones + datos sintéticos (sin copiar bases reales).
2. Concede al usuario de aplicación solo `SELECT/INSERT/UPDATE/DELETE` sobre la base *_test/*_e2e.
3. Arranca PHP en el puerto 8001 con `DB_NAME=hotel_lockers_test`.
4. Ejecuta Playwright y detiene el servidor incluso si hay fallos.

## Ejecución manual
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/setup-test-db.ps1 -TestDb hotel_lockers_test
$env:DB_NAME='hotel_lockers_test'
$env:PLAYWRIGHT_BASE_URL='http://127.0.0.1:8001'
php -S 127.0.0.1:8001 -t public
# En otra terminal:
npx playwright test --config=tests/playwright.config.js
```

## Requisitos previos
1. PHP 8.2 y MySQL/MariaDB activos.
2. `node_modules` con `@playwright/test`.
3. Chrome o Edge instalado.
4. `.env` local con credenciales de app y `MYSQL_ROOT_PWD`/root local para crear DB de prueba.

## Reglas
- Usar siempre datos sintéticos y base `*_test`/`*_e2e`.
- Prohibido copiar o ejecutar pruebas destructivas sobre bases reales.
- No declarar pruebas superadas sin ejecutarlas ni adjuntar resultados.
