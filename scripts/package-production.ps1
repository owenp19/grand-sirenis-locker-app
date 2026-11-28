#requires -Version 5.1
<#
.SINOPSIS
    Genera un paquete ZIP de producción sin respaldos, credenciales ni evidencias de pruebas.

.DESCRIPCIÓN
    Origen: exclusivamente archivos versionados (git ls-files) que pasan una lista de
    inclusión explícita. Por defecto se ignoran storage/, tests/, node_modules/, logs/,
    .git/, scripts/, docs/ai-memory/, .env, db/seed.sql y artefactos temporales.
    No elimina ni modifica respaldos originales, no toca la base de datos y no despliega.
    Genera además un inventario y verifica el ZIP final con un segundo análisis.

.EJEMPLO
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/package-production.ps1
#>
[CmdletBinding()]
param(
    [string]$OutputDir = '',
    [string]$Prefix = 'grand-sirenis-locker-app-production'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutputDir)) { $OutputDir = Join-Path $root 'dist' }
Set-Location -LiteralPath $root

function Test-ForbiddenEntry([string]$RelativePath) {
    $p = $RelativePath -replace '\\', '/'
    if ($p -eq '.env.example' -or $p -like '*/.env.example') { return $false }
    if ($p -match '(?i)(^|/)(storage|tests|node_modules|logs|runtime|playwright-report|test-results|\.git)(/|$)') { return $true }
    if ($p -match '(?i)(^|/)\.env($|\.)') { return $true }
    if ($p -eq 'db/seed.sql' -or $p -like '*/db/seed.sql') { return $true }
    if ($p -match '(?i)\.(bak|zip|7z|gz|tar|log|tmp)$') { return $true }
    if ($p -match '(?i)\.sql$' -and $p -notlike 'db/*') { return $true }
    return $false
}

function Read-ZipNames([string]$ZipPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        return @($archive.Entries | ForEach-Object { $_.FullName -replace '\\', '/' })
    }
    finally { $archive.Dispose() }
}

$tracked = @(git ls-files)
$allowed = @($tracked | Where-Object {
    $p = $_ -replace '\\', '/'
    if ($p -eq '.env.example') { return $true }
    if ($p -match '(?i)(^|/)\.env($|\.)') { return $false }
    if ($p -match '(?i)\.(bak|zip|7z|gz|tar|log|tmp)$') { return $false }
    if ($p -like 'public/*') { return $true }
    if ($p -like 'private/*' -and $p -notlike 'private/runtime/*') { return $true }
    if ($p -like 'db/*' -and $p -ne 'db/seed.sql') { return $true }
    if ($p -in @('.htaccess', 'README.md', 'docs/deploy.md')) { return $true }
    return $false
})

if ($allowed.Count -eq 0) { throw 'No se encontraron archivos incluibles; revisa el repositorio.' }
$changed = @(git diff --name-only -- $allowed)
if ($changed.Count -gt 0) {
    throw 'Hay cambios sin commitear en archivos incluidos. Confirma los cambios antes de empaquetar: ' + ($changed -join ', ')
}

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$zip = Join-Path $OutputDir "${Prefix}_$stamp.zip"
$inventory = Join-Path $OutputDir "${Prefix}_$stamp.inventory.txt"
$stage = Join-Path $OutputDir ".stage_$stamp"
New-Item -ItemType Directory -Force -Path $OutputDir, $stage | Out-Null

try {
    foreach ($relative in $allowed) {
        $source = Join-Path $root $relative
        $destination = Join-Path $stage $relative
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
        Copy-Item -LiteralPath $source -Destination $destination -Force
    }

    # Inventario: ruta relativa y tamaño en bytes.
    $rows = @($allowed | Sort-Object | ForEach-Object {
        $item = Get-Item -LiteralPath (Join-Path $stage $_)
        '{0}`t{1}' -f $_, $item.Length
    })
    [System.IO.File]::WriteAllLines($inventory, $rows, (New-Object System.Text.UTF8Encoding($false)))

    # Revisión de secretos en texto plano (no imprime el valor encontrado).
    $patterns = @(
        '(?i)BEGIN (RSA|OPENSSH|EC|DSA|PGP) PRIVATE KEY',
        'AKIA[0-9A-Z]{16}',
        '(?i)\bDB_PASSWORD\s*=\s*(?!REEMPLAZAR|CAMBIAR|cambia_|TU_|<|example|\$|CLAVE_SEGURA)["'']?[^\s"'']+'
    )
    $extensions = @('.php', '.js', '.css', '.html', '.htm', '.md', '.json', '.sql', '.txt', '.example', '.webmanifest')
    $hits = @()
    foreach ($file in Get-ChildItem -LiteralPath $stage -Recurse -File -Force) {
        if ($file.Extension -notin $extensions) { continue }
        $relative = $file.FullName.Substring($stage.Length + 1)
        $lines = @(Get-Content -LiteralPath $file.FullName)
        for ($i = 0; $i -lt $lines.Count; $i++) {
            foreach ($pattern in $patterns) {
                if ($lines[$i] -match $pattern) { $hits += "${relative}:$($i + 1) [posible secreto]" }
            }
        }
    }
    if ($hits.Count -gt 0) { throw 'Se detectaron posibles secretos: ' + ($hits -join '; ') }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Add-Type -AssemblyName System.IO.Compression
    $stream = [System.IO.File]::Open($zip, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write)
    try {
        $archive = [System.IO.Compression.ZipArchive]::new($stream, [System.IO.Compression.ZipArchiveMode]::Create, $false)
        try {
            foreach ($file in Get-ChildItem -LiteralPath $stage -Recurse -File -Force) {
                $relative = ($file.FullName.Substring($stage.Length + 1) -replace '\\', '/')
                $entry = $archive.CreateEntry($relative, [System.IO.Compression.CompressionLevel]::Optimal)
                $inputStream = [System.IO.File]::OpenRead($file.FullName)
                try {
                    $outputStream = $entry.Open()
                    try { $inputStream.CopyTo($outputStream) }
                    finally { $outputStream.Dispose() }
                }
                finally { $inputStream.Dispose() }
            }
        }
        finally { $archive.Dispose() }
    }
    finally { $stream.Dispose() }

    # Segundo análisis: reabrir el ZIP y comprobar entradas y cantidad.
    $names = @(Read-ZipNames $zip)
    $bad = @($names | Where-Object { Test-ForbiddenEntry $_ })
    if ($bad.Count -gt 0) { throw 'El ZIP contiene entradas prohibidas: ' + ($bad -join ', ') }
    if ($names.Count -ne $allowed.Count) {
        throw "El ZIP tiene $($names.Count) entradas pero el inventario tiene $($allowed.Count)."
    }

    Write-Host "ZIP: $zip"
    Write-Host "Inventario: $inventory"
    Write-Host "Archivos incluidos: $($allowed.Count)"
}
finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
