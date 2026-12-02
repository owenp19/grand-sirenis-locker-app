#requires -Version 5.1
<#
.SINOPSIS
    Instala una clave SSH dedicada para desplegar Grand Sirenis Locker App en Hostinger.
.DESCRIPCIÓN
    Lee la configuración local ignorada por Git, genera la clave si no existe y la
    autoriza en el servidor usando la contraseña SSH cifrada con DPAPI de Windows.
    Después valida que el acceso sin contraseña funcione.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$deployDir = Join-Path $root 'storage\deploy'
$configPath = Join-Path $deployDir 'hostinger.json'
$secretPath = Join-Path $deployDir 'credentials.xml'

function Resolve-ConfigPath([string]$value) {
    return $value.Replace('%PROJECT_ROOT%', $root).Replace('%USERPROFILE%', $env:USERPROFILE)
}

function Invoke-Ssh([string[]]$Arguments) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & ssh @Arguments 2>&1
        $code = $LASTEXITCODE
        return [pscustomobject]@{ Output = @($output); Code = $code }
    } finally {
        $ErrorActionPreference = $previous
    }
}

if (-not (Test-Path -LiteralPath $configPath)) {
    throw "No existe $configPath. Crea la configuración local antes de continuar."
}

$cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
$keyPath = Resolve-ConfigPath $cfg.sshKey
$knownHosts = Resolve-ConfigPath $cfg.knownHosts
$keyDir = Split-Path -Parent $keyPath
New-Item -ItemType Directory -Force -Path $keyDir, (Split-Path -Parent $knownHosts) | Out-Null

if (-not (Test-Path -LiteralPath $keyPath)) {
    Write-Host "Generando clave SSH dedicada..."
    $keygen = 'ssh-keygen -q -t ed25519 -N "" -C "grand-sirenis-deploy" -f "' + $keyPath + '"'
    & cmd.exe /c $keygen
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo generar la clave SSH.' }
}

if (-not (Test-Path -LiteralPath "$keyPath.pub")) {
    throw "Falta la clave pública $keyPath.pub"
}

$sshArgs = @(
    '-p', "$($cfg.sshPort)",
    '-i', $keyPath,
    '-o', 'IdentitiesOnly=yes',
    '-o', "UserKnownHostsFile=$knownHosts",
    '-o', 'StrictHostKeyChecking=accept-new',
    '-o', 'ConnectTimeout=15'
)

$target = "$($cfg.sshUser)@$($cfg.sshHost)"
$test = Invoke-Ssh ($sshArgs + @('-o', 'BatchMode=yes', $target, 'echo OK'))
if ($test.Code -eq 0) {
    Write-Host "Acceso SSH con clave: OK"
    Write-Host "Clave: $keyPath"
    exit 0
}

if (-not (Test-Path -LiteralPath $secretPath)) {
    throw "No existe $secretPath. Guarda primero las credenciales cifradas."
}

$secrets = Import-Clixml -LiteralPath $secretPath
if ($null -eq $secrets.SshPassword) {
    throw 'No hay contraseña SSH guardada en credentials.xml.'
}

$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secrets.SshPassword)
try {
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
} finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
}

$askpass = Join-Path ([IO.Path]::GetTempPath()) ("gs-hostinger-askpass-{0}.cmd" -f ([guid]::NewGuid().ToString('N')))
$escaped = $plain -replace '%', '%%'
$escaped = $escaped -replace '([&<>\|^])', '^$1'
Set-Content -LiteralPath $askpass -Value "@echo off`r`necho $escaped" -Encoding ASCII

$publicKey = (Get-Content -LiteralPath "$keyPath.pub" -Raw).Trim()
$publicKey64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($publicKey))
$installCommand = "umask 077; mkdir -p ~/.ssh; touch ~/.ssh/authorized_keys; chmod 700 ~/.ssh; chmod 600 ~/.ssh/authorized_keys; echo $publicKey64 | base64 -d >> ~/.ssh/authorized_keys; sort -u ~/.ssh/authorized_keys -o ~/.ssh/authorized_keys; echo INSTALLED"

$env:SSH_ASKPASS = $askpass
$env:SSH_ASKPASS_REQUIRE = 'force'
$env:DISPLAY = 'localhost:0'
try {
    Write-Host "Autorizando clave en el servidor..."
    $install = Invoke-Ssh ($sshArgs + @('-o', 'PubkeyAuthentication=no', '-o', 'PreferredAuthentications=password', '-o', 'NumberOfPasswordPrompts=1', $target, $installCommand))
    if ($install.Code -ne 0 -or ($install.Output -join "`n") -notmatch 'INSTALLED') {
        throw "No se pudo autorizar la clave SSH: $($install.Output -join ' ')"
    }
} finally {
    Remove-Item -LiteralPath $askpass -Force -ErrorAction SilentlyContinue
    Remove-Item Env:\SSH_ASKPASS -ErrorAction SilentlyContinue
    Remove-Item Env:\SSH_ASKPASS_REQUIRE -ErrorAction SilentlyContinue
    Remove-Item Env:\DISPLAY -ErrorAction SilentlyContinue
    if (Get-Variable plain -ErrorAction SilentlyContinue) { $plain = $null }
}

$test = Invoke-Ssh ($sshArgs + @('-o', 'BatchMode=yes', $target, 'echo OK'))
if ($test.Code -ne 0) {
    throw "La clave se instaló pero la validación falló: $($test.Output -join ' ')"
}

Write-Host "Acceso SSH con clave: OK"
Write-Host "Clave: $keyPath"
