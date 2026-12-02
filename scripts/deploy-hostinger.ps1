#requires -Version 5.1
<#
.SINOPSIS
    Despliega los cambios locales de Grand Sirenis Locker App en Hostinger.
.DESCRIPCIÓN
    Genera un paquete limpio de producción, lo sube por SCP, crea un respaldo
    remoto y reemplaza el código sin tocar el .env ni la base de datos.
    No aplica migraciones de base de datos.
.EJEMPLO
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/deploy-hostinger.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$deployDir = Join-Path $root 'storage\deploy'
$configPath = Join-Path $deployDir 'hostinger.json'
$pkgDir = Join-Path $deployDir 'package'

function Resolve-ConfigPath([string]$value) {
    return $value.Replace('%PROJECT_ROOT%', $root).Replace('%USERPROFILE%', $env:USERPROFILE)
}

function Invoke-External([string]$FilePath, [string[]]$Arguments) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $FilePath @Arguments 2>&1
        $code = $LASTEXITCODE
        return [pscustomobject]@{ Output = @($output); Code = $code }
    } finally {
        $ErrorActionPreference = $previous
    }
}

if (-not (Test-Path -LiteralPath $configPath)) {
    throw "No existe $configPath."
}

$cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
$keyPath = Resolve-ConfigPath $cfg.sshKey
$knownHosts = Resolve-ConfigPath $cfg.knownHosts
$target = "$($cfg.sshUser)@$($cfg.sshHost)"

if (-not (Test-Path -LiteralPath $keyPath)) {
    throw "No existe la clave SSH. Ejecuta primero: scripts\setup-hostinger-ssh.ps1"
}

New-Item -ItemType Directory -Force -Path $pkgDir, (Split-Path -Parent $knownHosts) | Out-Null
Get-ChildItem -LiteralPath $pkgDir -File -ErrorAction SilentlyContinue | Remove-Item -Force

Write-Host '[1/5] Generando paquete de producción...'
& (Join-Path $PSScriptRoot 'package-production.ps1') -OutputDir $pkgDir

$zip = Get-ChildItem -LiteralPath $pkgDir -Filter '*.zip' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($null -eq $zip) { throw 'No se generó el ZIP de producción.' }

$remoteZip = "/tmp/gs-deploy-$([guid]::NewGuid().ToString('N')).zip"
$sshArgs = @(
    '-p', "$($cfg.sshPort)",
    '-i', $keyPath,
    '-o', 'IdentitiesOnly=yes',
    '-o', "UserKnownHostsFile=$knownHosts",
    '-o', 'StrictHostKeyChecking=accept-new',
    '-o', 'BatchMode=yes',
    '-o', 'ConnectTimeout=20'
)
$scpArgs = @(
    '-q',
    '-P', "$($cfg.sshPort)",
    '-i', $keyPath,
    '-o', 'IdentitiesOnly=yes',
    '-o', "UserKnownHostsFile=$knownHosts",
    '-o', 'StrictHostKeyChecking=accept-new',
    '-o', 'BatchMode=yes',
    '-o', 'ConnectTimeout=20'
)

Write-Host '[2/5] Subiendo paquete...'
$scp = Invoke-External 'scp' ($scpArgs + @($zip.FullName, "${target}:$remoteZip"))
if ($scp.Code -ne 0) {
    throw "Falló la subida del paquete por SCP: $($scp.Output -join ' ')"
}

$siteHost = ([uri]$cfg.siteUrl).Host
$remoteScript = @'
set -euo pipefail
DOM="__DOM__"
PH="__PH__"
PKG="__PKG__"
SITE_HOST="__SITE_HOST__"

[ -f "$PKG" ] || { echo "Falta el paquete $PKG"; exit 1; }
[ -f "$DOM/.env" ] || { echo "Falta $DOM/.env en producción"; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP" "$PKG"' EXIT

echo "[3/5] Validando paquete..."
unzip -q "$PKG" -d "$TMP"
for f in public/index.php public/api.php public/.htaccess private/bootstrap.php private/config.php vendor/autoload.php db/schema.sql; do
  [ -f "$TMP/$f" ] || { echo "Falta $f en el paquete"; exit 1; }
done
find "$TMP/public" "$TMP/private" -name '*.php' -print0 | while IFS= read -r -d '' f; do
  php -l "$f" >/dev/null || { echo "Error de sintaxis PHP: $f"; exit 1; }
done

mkdir -p "$HOME/backups"
STAMP=$(date +%Y%m%d_%H%M%S)
BK="$HOME/backups/predeploy_$STAMP.tar.gz"
echo "[4/5] Respaldo: $BK"
tar -czf "$BK" -C "$DOM" public_html private db vendor composer.json composer.lock README.md

echo "[5/5] Publicando..."
find "$PH" -mindepth 1 -maxdepth 1 ! -name '.well-known' -exec rm -rf {} +
cp -a "$TMP/public/." "$PH/"

for d in private db vendor; do
  rm -rf "$DOM/$d"
  cp -a "$TMP/$d" "$DOM/$d"
done
for f in composer.json composer.lock README.md .env.example; do
  if [ -f "$TMP/$f" ]; then cp -a "$TMP/$f" "$DOM/$f"; fi
done
chmod 600 "$DOM/.env"

for path in /login.php /assets/css/app.css /manifest.webmanifest '/api.php?resource=health'; do
  code=$(curl -sk -o /dev/null -w '%{http_code}' -H "Host: $SITE_HOST" "https://127.0.0.1$path" || true)
  echo "  $code $path"
  [ "$code" = "200" ] || { echo "Verificación HTTP fallida: $path"; exit 1; }
done

echo "BACKUP=$BK"
echo "DEPLOY=OK"
'@

$remoteScript = $remoteScript.
    Replace('__DOM__', $cfg.remoteRoot).
    Replace('__PH__', $cfg.remotePublic).
    Replace('__PKG__', $remoteZip).
    Replace('__SITE_HOST__', $siteHost)

$encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($remoteScript))
$remote = Invoke-External 'ssh' ($sshArgs + @($target, "echo $encoded | base64 -d | bash"))
$remote.Output | Out-Host
if ($remote.Code -ne 0) { throw 'Falló el despliegue remoto.' }

Write-Host '[verificación] Comprobando sitio público...'
$checks = @('/login.php', '/assets/css/app.css', '/manifest.webmanifest', '/api.php?resource=health')
foreach ($path in $checks) {
    $url = $cfg.siteUrl.TrimEnd('/') + $path
    $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 30
    if ($response.StatusCode -ne 200) {
        throw "Verificación pública fallida: $url devolvió $($response.StatusCode)"
    }
    Write-Host "  OK $($response.StatusCode) $path"
}

Write-Host "Despliegue completado: $($cfg.siteUrl)"
