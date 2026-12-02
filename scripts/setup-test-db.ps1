#requires -Version 5.1
<#
.SINOPSIS
    Crea o reinicia una base de datos aislada de pruebas desde schema + datos sintéticos.

.DESCRIPCIÓN
    Crea la base destino desde db/schema.sql, aplica migraciones y carga únicamente
    datos sintéticos (lockers, sin usuarios/movimientos reales). Nunca copia bases reales.
    Requiere privilegios administrativos MySQL (root local).

.NOTAS
    La base destino debe terminar en _test o _e2e. No imprime contraseñas.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$TestDb,
    [string]$RootUser = 'root',
    [switch]$ConfirmReset
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Read-DotEnv([string]$Path) {
    $values = @{}
    if (Test-Path $Path) {
        Get-Content $Path | ForEach-Object {
            if ($_ -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
                $values[$matches[1]] = $matches[2].Trim().Trim('"').Trim("'")
            }
        }
    }
    return $values
}

if ($TestDb -notmatch '^[A-Za-z0-9_]+$') { throw 'Nombre de base de pruebas inválido.' }
if ($TestDb -notmatch '_(test|e2e)$') {
    throw "Destino bloqueado: '$TestDb' debe terminar en _test o _e2e."
}

$bin = 'C:\xampp\mysql\bin'
$mysql = Join-Path $bin 'mysql.exe'
if (-not (Test-Path $mysql)) { $mysql = (Get-Command mysql -ErrorAction Stop).Source }

$dotenv = Read-DotEnv (Join-Path $root '.env')
$appUser = if ($dotenv.ContainsKey('DB_USER') -and $dotenv['DB_USER']) { $dotenv['DB_USER'] } else { '' }
if (-not $appUser -or $appUser -notmatch '^[A-Za-z0-9_.-]+$') { throw 'DB_USER inválido/ausente en .env.' }

$dbNameLocal = if ($dotenv.ContainsKey('DB_NAME') -and $dotenv['DB_NAME']) { $dotenv['DB_NAME'] } else { '' }
if ($dbNameLocal -and $TestDb -ieq $dbNameLocal) { throw "Bloqueado: '$TestDb' coincide con DB_NAME local ('$dbNameLocal'). No se usa la base real para pruebas." }

$rootPassword = $env:MYSQL_ROOT_PWD
if (-not $rootPassword -and $dotenv.ContainsKey('MYSQL_ROOT_PWD')) { $rootPassword = $dotenv['MYSQL_ROOT_PWD'] }
$previousPassword = $env:MYSQL_PWD
$schema = Join-Path $root 'db\schema.sql'
if (-not (Test-Path $schema)) { throw 'No existe db/schema.sql.' }

$seed = Join-Path $env:TEMP "locker_seed_$([guid]::NewGuid().ToString('N')).sql"
try {
    $lines = @('SET NAMES utf8mb4;')
    for ($b = 1; $b -le 13; $b++) {
        for ($n = 1; $n -le 12; $n++) {
            $id = ('{0}-{1:00}' -f $b, $n)
            $lines += "INSERT INTO lockers (id,block_no,locker_no,status) VALUES ('$id',$b,$n,'Disponible');"
        }
    }
    [IO.File]::WriteAllLines($seed, $lines, [Text.UTF8Encoding]::new($false))

    if ($rootPassword) { $env:MYSQL_PWD = $rootPassword } else { Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue }

    Write-Host "Recreando base de pruebas '$TestDb' (solo sintética)..." -ForegroundColor Cyan
    $exists = (& $mysql -u $RootUser -N -e "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$TestDb'" 2>&1).Trim()
    $createdByUs = $false
    if ($exists -eq 0) { $createdByUs = $true }
    elseif (-not $ConfirmReset) { throw "Base '$TestDb' ya existe. Reautorice con -ConfirmReset (solo bases *_test/_e2e)." }
    & $mysql -u $RootUser -e "DROP DATABASE IF EXISTS ``$TestDb``; CREATE DATABASE ``$TestDb`` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "No se pudo recrear '$TestDb'." }

    Write-Host 'Importando schema.sql...' -ForegroundColor Cyan
    cmd /c "`"$mysql`" -u $RootUser `"$TestDb`" < `"$schema`"" 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'Fallo al importar schema.sql.' }

    $migrations = @(Get-ChildItem (Join-Path $root 'db\migrations') -Filter *.sql -File | Sort-Object Name)
    foreach ($m in $migrations) {
        Write-Host "Aplicando migración $($m.Name)..." -ForegroundColor DarkCyan
        cmd /c "`"$mysql`" -u $RootUser `"$TestDb`" < `"$($m.FullName)`"" 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Fallo migración $($m.Name)." }
    }

    Write-Host 'Cargando datos sintéticos...' -ForegroundColor Cyan
    cmd /c "`"$mysql`" -u $RootUser `"$TestDb`" < `"$seed`"" 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'Fallo al cargar datos sintéticos.' }

    Write-Host "Otorgando privilegios mínimos a '$appUser'..." -ForegroundColor Cyan
    & $mysql -u $RootUser -e "GRANT SELECT, INSERT, UPDATE ON ``$TestDb``.* TO '$appUser'@'%'; FLUSH PRIVILEGES;" 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'No se pudieron otorgar privilegios.' }
    $grants = ((& $mysql -u $RootUser -N -e "SHOW GRANTS FOR '$appUser'@'%'" 2>&1) -join ' | ')
    Write-Host "Grants '$appUser'@'%': $grants" -ForegroundColor Gray

    $counts = & $mysql -u $RootUser -N -e "SELECT (SELECT COUNT(*) FROM ``$TestDb``.lockers), (SELECT COUNT(*) FROM ``$TestDb``.users), (SELECT COUNT(*) FROM ``$TestDb``.movements);" 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo verificar la base de pruebas.' }
    Write-Host "Base de pruebas lista (sintética). Lockers/Usuarios/Movimientos: $counts" -ForegroundColor Green
} finally {
    if ($createdByUs) { & $mysql -u $RootUser -e "DROP DATABASE IF EXISTS ``$TestDb``" | Out-Null }
    if ($null -ne $previousPassword) { $env:MYSQL_PWD = $previousPassword } else { Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue }
    if (Test-Path $seed) { Remove-Item $seed -Force }
}
