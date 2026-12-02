# Sincronización local → Hostinger

La web de producción es:

`https://metric-seashell-gull-68.hostingersite.com`

## Archivos locales (no se suben a Git)

- `storage/deploy/hostinger.json`: host, usuario, rutas, URL y datos de la base.
- `storage/deploy/credentials.xml`: contraseñas cifradas con DPAPI de Windows.
- `storage/deploy/package/`: último paquete de producción generado.
- `~/.ssh/grand_sirenis_hostinger_ed25519`: clave SSH dedicada al despliegue.

La carpeta `storage/` ya está ignorada por `.gitignore`.

## Preparación única

Ya está realizada. Si se pierde la clave SSH, volver a ejecutar:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\setup-hostinger-ssh.ps1
```

El script genera la clave si falta y la autoriza en el servidor usando la contraseña SSH cifrada.

## Desplegar cambios

Después de terminar y probar los cambios en local:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\deploy-hostinger.ps1
```

También está disponible como tarea de VS Code:

`Grand Sirenis Locker: desplegar a Hostinger`

## Qué hace

1. Genera un paquete limpio con `scripts/package-production.ps1`.
2. Valida sintaxis PHP antes de publicar.
3. Sube el paquete por SCP.
4. Crea un respaldo remoto en `~/backups/predeploy_*.tar.gz`.
5. Reemplaza `public_html/`, `private/`, `db/` y `vendor/` en producción.
6. Conserva intacto el `.env` de producción.
7. Verifica login, CSS, manifest y API.

## Qué no hace

- No modifica la base de datos ni aplica migraciones.
- No sube `.env`, respaldos, tests ni secretos.
- No elimina `public_html/.well-known/`.

Las migraciones de base de datos se siguen aplicando de forma consciente según `docs/deploy.md`.
