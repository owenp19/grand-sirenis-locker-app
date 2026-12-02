#requires -Version 5.1
<#
.SINOPSIS
    Prepara el retiro seguro de dos respaldos SQL históricos sin cifrar.
.DESCRIPCIÓN
    Copia ambos SQL a una ruta absoluta externa al proyecto, conservando nombres,
    y valida tamaño y SHA256 antes de considerar válida la copia.
    No abre ni imprime el contenido SQL. No elimina originales salvo -ConfirmMove.
    No toca respaldos cifrados .enc.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Destination,
    [switch]$ConfirmEncryptedDestination,
    [switch]$ConfirmMove
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$project = (Get-Item -LiteralPath $root -ErrorAction Stop).FullName

if ([string]::IsNullOrWhiteSpace($Destination)) { throw 'Destino requerido.' }
if (-not [IO.Path]::IsPathRooted($Destination)) { throw 'El destino debe ser una ruta absoluta.' }
if (-not $ConfirmEncryptedDestination) {
    throw 'Debe confirmar cifrado de almacenamiento en el destino (-ConfirmEncryptedDestination).'
}

$destItem = Get-Item -LiteralPath ([IO.Path]::GetFullPath($Destination)) -ErrorAction SilentlyContinue
if (-not $destItem -or -not $destItem.PSIsContainer) { throw 'El destino debe ser un directorio existente.' }

$sep = [IO.Path]::DirectorySeparatorChar
$dest = $destItem.FullName.TrimEnd($sep, [IO.Path]::AltDirectorySeparatorChar)
$forbidden = @(
    $project,
    (Join-Path $project 'public'),
    (Join-Path $project 'storage'),
    (Join-Path $project 'backups')
)
foreach ($bad in $forbidden) {
    $b = $bad.TrimEnd($sep, [IO.Path]::AltDirectorySeparatorChar)
    if ($dest.Equals($b, [StringComparison]::OrdinalIgnoreCase) -or
        $dest.StartsWith($b + $sep, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Destino rechazado: '$dest' está dentro de '$b'."
    }
}

function Get-Fingerprint([string]$Path) {
    $item = Get-Item -LiteralPath $Path -ErrorAction Stop
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
    return [pscustomobject]@{ Path = $item.FullName; Length = $item.Length; Sha256 = $hash }
}

$sources = @(
    'storage/backups/hotel_lockers_2026-11-17_20-20-21.sql',
    'storage/backups/hotel_lockers_antiguo_2026-11-21_20-07-24.sql'
)

foreach ($rel in $sources) {
    $srcPath = Join-Path $project ($rel -replace '/', $sep)
    if (-not (Test-Path -LiteralPath $srcPath -PathType Leaf)) { throw "No existe: $rel" }
    if ($srcPath -match '(?i)\.enc$') { throw "No se procesan respaldos cifrados: $rel" }

    $before = Get-Fingerprint $srcPath
    $name = [IO.Path]::GetFileName($before.Path)
    $dstPath = Join-Path $dest $name

    if (Test-Path -LiteralPath $dstPath) {
        $existing = Get-Fingerprint $dstPath
        if ($existing.Length -ne $before.Length -or $existing.Sha256 -ne $before.Sha256) {
            throw "Existe un archivo distinto con el mismo nombre: $dstPath"
        }
        Write-Host "OK: ya presente y validado $name"
    } else {
        Copy-Item -LiteralPath $srcPath -Destination $dstPath -ErrorAction Stop
        $after = Get-Fingerprint $dstPath
        if ($after.Length -ne $before.Length -or $after.Sha256 -ne $before.Sha256) {
            Remove-Item -LiteralPath $dstPath -Force -ErrorAction SilentlyContinue
            throw "Validación SHA256/tamaño fallida para $name; copia eliminada."
        }
        Write-Host "OK: copiado y validado $name"
    }

    if ($ConfirmMove) {
        Move-Item -LiteralPath $srcPath -Destination $dstPath -Force -ErrorAction Stop
        $moved = Get-Fingerprint $dstPath
        if ($moved.Length -ne $before.Length -or $moved.Sha256 -ne $before.Sha256) {
            throw "Validación posterior al movimiento fallida para $name."
        }
        Write-Host "OK: original movido $name"
    }
}

if ($ConfirmMove) { Write-Host 'Procedimiento completado: originales movidos.' }
else { Write-Host 'Procedimiento completado: originales conservados (sin -ConfirmMove).' }
