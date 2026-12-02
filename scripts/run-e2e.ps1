#requires -Version 5.1
<#
.SINOPSIS
    Ejecuta las pruebas E2E de Playwright contra una base aislada.

.DESCRIPCIÓN
    1) Crea/reinicia la base de pruebas desde schema + datos sintéticos.
    2) Arranca PHP en un puerto de pruebas con DB_NAME aislado.
    3) Ejecuta Playwright (Chrome/Edge del sistema).
    4) Detiene el servidor siempre, incluso si hay fallos.

.NOTAS
    No toca bases reales ni copia datos de producción. No instala dependencias.
#>
[CmdletBinding()]
param(
    [int]$Port = 8001,
    [string]$Browser = 'chromium',
    [string]$TestDb = 'hotel_lockers_test',
    [switch]$SkipReset,
    [switch]$ConfirmReset
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$public = Join-Path $root 'public'

function Test-TcpPort([string]$TargetHost, [int]$TargetPort, [int]$TimeoutMs = 500) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync($TargetHost, $TargetPort)
        return ($task.Wait($TimeoutMs) -and $client.Connected)
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

$php = Get-Command php -ErrorAction SilentlyContinue
if ($php) { $phpPath = $php.Source }
elseif (Test-Path 'C:\xampp\php\php.exe') { $phpPath = 'C:\xampp\php\php.exe' }
else { throw 'PHP no encontrado.' }

if (Test-TcpPort '127.0.0.1' $Port 500) {
    throw "El puerto $Port ya esta en uso. Deten el servidor anterior o usa -Port."
}

if ($TestDb -notmatch '_(test|e2e)$') { throw "Destino bloqueado: '$TestDb' debe terminar en _test o _e2e." }
if (-not $SkipReset) {
    & (Join-Path $PSScriptRoot 'setup-test-db.ps1') -TestDb $TestDb -ConfirmReset:$ConfirmReset
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la preparacion de la base de pruebas.' }
}

$throttle = Join-Path $root 'private\runtime\login-throttle.json'
if (Test-Path $throttle) { Remove-Item $throttle -Force }

$previousDbName = $env:DB_NAME
$previousBaseUrl = $env:PLAYWRIGHT_BASE_URL
$env:DB_NAME = $TestDb
$env:PLAYWRIGHT_BASE_URL = "http://127.0.0.1:$Port"

$process = Start-Process -FilePath $phpPath `
    -ArgumentList @('-S', "127.0.0.1:$Port", '-t', $public) `
    -WorkingDirectory $root -PassThru -WindowStyle Hidden

$exitCode = 1
try {
    $ready = $false
    $lastDiag = 'sin respuesta de health'
    for ($i = 0; $i -lt 40; $i++) {
        try {
            $response = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/api.php?resource=health" -UseBasicParsing -TimeoutSec 2
            $json = $null
            try { $json = $response.Content | ConvertFrom-Json } catch { $lastDiag = "health no JSON (HTTP $($response.StatusCode))" }
            if ($json) {
                $dbOk = ($json.database -eq $true) -or ($json.database -eq 1) -or ($json.database -eq '1')
                $ok = ($json.ok -eq $true) -or ($json.ok -eq 1) -or ($json.ok -eq '1')
                if ($response.StatusCode -eq 200 -and $dbOk -and $ok) { $ready = $true; break }
                $lastDiag = "HTTP $($response.StatusCode) ok=$($json.ok) db=$($json.database)"
            }
        } catch { $lastDiag = $_.Exception.Message }
        Start-Sleep -Milliseconds 250
    }
    if (-not $ready) {
        throw "Backend E2E no listo. Diagnóstico: $lastDiag. Verifica PHP, MySQL activo, .env/credenciales y DB de prueba '$TestDb' (solo *_test/*_e2e)."
    }

    Push-Location $root
    try {
        Write-Host "Playwright contra $env:PLAYWRIGHT_BASE_URL (base $TestDb)" -ForegroundColor Cyan
        & npx playwright test --config=tests/playwright.config.js --project=$Browser 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        Pop-Location
    }
} finally {
    if (-not $process.HasExited) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    }
    if ($null -eq $previousDbName) { Remove-Item Env:DB_NAME -ErrorAction SilentlyContinue }
    else { $env:DB_NAME = $previousDbName }
    if ($null -eq $previousBaseUrl) { Remove-Item Env:PLAYWRIGHT_BASE_URL -ErrorAction SilentlyContinue }
    else { $env:PLAYWRIGHT_BASE_URL = $previousBaseUrl }
}

if ($exitCode -eq 0) {
    Write-Host 'E2E: TODAS LAS PRUEBAS PASARON' -ForegroundColor Green
} else {
    Write-Host "E2E: PRUEBAS FALLIDAS (codigo $exitCode)" -ForegroundColor Red
}
exit $exitCode
