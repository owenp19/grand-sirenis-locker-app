#requires -Version 5.1
<#
.SINOPSIS
    Genera un paquete ZIP de producción limpio, sin secretos, respaldos ni artefactos de pruebas.

.DESCRIPCIÓN
    Empaqueta desde el árbol de trabajo (incluye cambios tracked/untracked) solo rutas
    permitidas explícitamente: public/, private/ (sin runtime), db/ (sin seed/dumps),
    .htaccess, README.md, docs/deploy.md, .env.example. Excluye .env, storage/backups,
    tests, logs/tmp, SQL reales, scripts/dev, node_modules, artefactos. No toca BD ni
    borra originales. Genera inventario y valida el ZIP con segundo análisis.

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
    $p = ($RelativePath -replace '\\', '/').TrimStart('/')
    if ($p -ieq '.env.example') { return $false }
    if ($p -match '(?i)(^|/)(\.git|\.github|storage|tests|node_modules|logs|runtime|playwright-report|test-results|dist|scripts|docs/ai-memory)(/|$)') { return $true }
    if ($p -match '(?i)(^|/)\.env($|\.)') { return $true }
    if ($p -match '(?i)(^|/).*(backup|dump|sirenis_locker_db|hotel_lockers).*\.(sql|bak|zip|7z|gz|tar)$') { return $true }
    if ($p -ieq 'db/seed.sql') { return $true }
    if ($p -match '(?i)\.(bak|zip|7z|gz|tar|log|tmp|sqlite|db)$') { return $true }
    if ($p -match '(?i)\.sql$' -and $p -notmatch '(?i)^db/(schema\.sql|migrations/[^/]+\.sql)$') { return $true }
    return $false
}

function Read-ZipNames([string]$ZipPath) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try { return @($archive.Entries | Where-Object { $_.FullName -notmatch '/$' } | ForEach-Object { $_.FullName -replace '\\', '/' }) }
    finally { $archive.Dispose() }
}

$allowedRoots = @('public','private','db','vendor')
$allowedFiles = @('.htaccess','README.md','docs/deploy.md','.env.example','composer.json','composer.lock')
$candidates = New-Object System.Collections.Generic.List[string]
foreach ($f in $allowedFiles) {
    if (Test-Path -LiteralPath (Join-Path $root $f)) { $candidates.Add(($f -replace '\\','/')) }
}
foreach ($d in $allowedRoots) {
    $base = Join-Path $root $d
    if (-not (Test-Path -LiteralPath $base)) { continue }
    Get-ChildItem -LiteralPath $base -Recurse -File -Force | ForEach-Object {
        $rel = $_.FullName.Substring($root.Length + 1) -replace '\\','/'
        $candidates.Add($rel)
    }
}

$allowed = @($candidates | Where-Object { -not (Test-ForbiddenEntry $_) } | Sort-Object -Unique)
if ($allowed.Count -eq 0) { throw 'No se encontraron archivos incluibles; revisa el repositorio.' }

# Verificación rápida de recursos críticos
$required = @('public/index.php','public/api.php','public/login.php','private/bootstrap.php','private/config.php','private/export_excel.php','private/templates/gestion_lockers.xlsx','private/templates/bitacora_movimientos.xlsx','vendor/autoload.php','db/schema.sql','.htaccess')
$missing = @($required | Where-Object { $_ -notin $allowed })
if ($missing.Count -gt 0) { throw 'Faltan archivos críticos en el paquete: ' + ($missing -join ', ') }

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
        @{ Name='private-key'; Regex='(?i)BEGIN (RSA|OPENSSH|EC|DSA|PGP) PRIVATE KEY' },
        @{ Name='aws-key'; Regex='AKIA[0-9A-Z]{16}' },
        @{ Name='db-password'; Regex='(?i)\bDB_PASSWORD\s*=\s*(?!REEMPLAZAR|CAMBIAR|cambia_|TU_|<|example|\$|CLAVE_SEGURA|""|'')["'']?[^\s"'']+' },
        @{ Name='generic-secret'; Regex='(?i)\b(api[_-]?key|secret|token|password)\b\s*[:=]\s*["''][^"'']{8,}["'']' }
    )
    $safeSecretFiles = @('vendor/composer/installed.json','vendor/composer/installed.php','composer.lock')
    $extensions = @('.php', '.js', '.css', '.html', '.htm', '.md', '.json', '.sql', '.txt', '.example', '.webmanifest', '.yml', '.yaml')
    $hits = @()
    foreach ($file in Get-ChildItem -LiteralPath $stage -Recurse -File -Force) {
        if ($file.Extension -notin $extensions) { continue }
        $relative = ($file.FullName.Substring($stage.Length + 1) -replace '\\','/')
        if ($safeSecretFiles -contains $relative) { continue }
        $lines = @(Get-Content -LiteralPath $file.FullName -ErrorAction SilentlyContinue)
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $line = $lines[$i]
            if ($line -match '(?i)autocomplete\s*=\s*["''][^"'']*password') { continue }
            if ($line -match '(?i)type\s*=\s*["'']password["'']') { continue }
            if ($line -match '(?i)password_(hash|verify|confirm|new|current)') { continue }
            if ($line -match '(?i)tu_contrase|REEMPLAZAR|CAMBIAR|example|placeholder') { continue }
            foreach ($p in $patterns) {
                if ($line -match $p.Regex) { $hits += "${relative}:$($i + 1) [posible secreto]" }
            }
        }
    }
    if ($hits.Count -gt 0) { throw 'Se detectaron posibles secretos (valores ocultos): ' + ($hits -join '; ') }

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

    # Segundo análisis: reabrir ZIP y validar entradas/cobertura.
    $names = @(Read-ZipNames $zip)
    $bad = @($names | Where-Object { Test-ForbiddenEntry $_ })
    if ($bad.Count -gt 0) { throw 'El ZIP contiene entradas prohibidas: ' + ($bad -join ', ') }
    if ($names.Count -ne $allowed.Count) {
        throw "El ZIP tiene $($names.Count) entradas pero el inventario tiene $($allowed.Count)."
    }
    $missingInZip = @($required | Where-Object { $_ -notin $names })
    if ($missingInZip.Count -gt 0) { throw 'El ZIP no contiene archivos críticos: ' + ($missingInZip -join ', ') }

    Write-Host "ZIP: $zip"
    Write-Host "Inventario: $inventory"
    Write-Host "Archivos incluidos: $($allowed.Count)"
}
finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
