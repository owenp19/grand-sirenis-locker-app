#requires -Version 5.1
<#
.SINOPSIS
    Restaura un respaldo SQL cifrado (autenticado) creado por backup-database.ps1.

.DESCRIPCIÓN
    Proceso de restauración:
      1. Lee el archivo .enc y verifica su formato (magic "GSLB", version).
      2. Pide la contraseña de cifrado (SecureString, nunca en línea de comandos).
      3. Deriva claves con PBKDF2-HMAC-SHA256 usando la sal del archivo.
      4. Verifica HMAC-SHA256 (integridad) ANTES de descifrar.
      5. Descifra AES-256-CBC a un archivo SQL temporal privado.
      6. Restaura mediante el cliente mysql.
      7. Elimina archivos temporales en el bloque finally, incluso si falla.

.NOTAS
    No elimina respaldos anteriores. No imprime secretos en stdout.
    Requiere mysql (XAMPP o PATH) y OpenSSL.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$BackupFile,
    [Parameter(Mandatory = $true)]
    [string]$DbName,
    [Parameter(Mandatory = $true)]
    [string]$DbHost,
    [Parameter(Mandatory = $true)]
    [int]$Port,
    [Parameter(Mandatory = $true)]
    [string]$User,
    [string]$SourceDbName = '',
    [string]$Password = '',
    [switch]$PromptPassword,
    [switch]$AllowRealRestore,
    [string]$ConfirmTargetDbName = '',
    [string]$LogFile = ''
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

function Write-Log {
    param([string]$Message)
    $time = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "$time $Message"
    try {
        $logDir = Split-Path $LogFile
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        Add-Content -Path $LogFile -Value $line
    } catch {}
}
function Assert-SafeDbName([string]$name,[string]$role){
    if([string]::IsNullOrWhiteSpace($name) -or $name -notmatch '^[A-Za-z0-9_]+$'){ throw "$role inválido." }
}
function Is-TestDb([string]$name){ return $name -match '_(test|e2e|migration|staging)$' }
function Protect-TempDir([string]$Path) {
    $acl = Get-Acl -Path $Path
    $currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($currentUser, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetAccessRule($rule)
    Set-Acl -Path $Path -AclObject $acl
}
function Invoke-AesCbc([byte[]]$Key,[byte[]]$Iv,[byte[]]$Data,[bool]$Encrypt) {
    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.KeySize = 256; $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC; $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.Key = $Key; $aes.IV = $Iv
        $transform = if ($Encrypt) { $aes.CreateEncryptor() } else { $aes.CreateDecryptor() }
        try { return $transform.TransformFinalBlock($Data, 0, $Data.Length) } finally { $transform.Dispose() }
    } finally { $aes.Dispose() }
}

$dotenv = Read-DotEnv (Join-Path $root '.env')
if (-not $LogFile) { $LogFile = Join-Path $root 'logs\restore.log' }
$encIter = if ($dotenv.ContainsKey('BACKUP_ENC_ITER') -and $dotenv['BACKUP_ENC_ITER']) { [int]$dotenv['BACKUP_ENC_ITER'] } else { 100000 }

Assert-SafeDbName $DbName 'DbName'
Assert-SafeDbName $User 'User'
if($Port -lt 1 -or $Port -gt 65535){ throw 'Port inválido.' }
if($SourceDbName -ne ''){ Assert-SafeDbName $SourceDbName 'SourceDbName' }
if($SourceDbName -ne '' -and $SourceDbName -eq $DbName){ throw 'Destino coincide con el origen. No se permite restaurar sobre la base de origen.' }

$allowEnv = ($env:GSL_ALLOW_REAL_RESTORE -eq '1')
if(-not (Is-TestDb $DbName)){
    if(-not ($AllowRealRestore -or $allowEnv)){ throw "Restauración en destino no test requiere -AllowRealRestore (destino '$DbName')." }
    if($ConfirmTargetDbName -ne $DbName){ throw "Debe confirmar el nombre exacto del destino con -ConfirmTargetDbName '$DbName'." }
} else {
    if($ConfirmTargetDbName -ne '' -and $ConfirmTargetDbName -ne $DbName){ throw "ConfirmTargetDbName no coincide con DbName." }
}

# Clave de cifrado (nunca en línea de comandos): solo env o prompt seguro
if (-not $Password) {
    $Password = if ($env:BACKUP_ENC_PWD) { $env:BACKUP_ENC_PWD } elseif ($dotenv.ContainsKey('BACKUP_ENC_PWD') -and $dotenv['BACKUP_ENC_PWD']) { $dotenv['BACKUP_ENC_PWD'] } else { '' }
}
if (-not $Password -and $PromptPassword) {
    $secure = Read-Host "Contraseña de cifrado del respaldo" -AsSecureString
    $ptr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $Password = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($ptr) }
    finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}
if (-not $Password -or $Password.Length -lt 8) {
    throw 'Falta contraseña de cifrado del respaldo (env BACKUP_ENC_PWD o -PromptPassword).'
}

# ── Localizar herramientas ────────────────────────────────────────────────────
$mysql = Get-Command mysql -ErrorAction SilentlyContinue
if ($mysql) { $mysqlPath = $mysql.Source }
elseif (Test-Path 'C:\xampp\mysql\bin\mysql.exe') { $mysqlPath = 'C:\xampp\mysql\bin\mysql.exe' }
else { throw 'No se encontro mysql. Revisa C:\xampp\mysql\bin\mysql.exe' }

if (-not (Test-Path $BackupFile)) { throw "No se encontro el archivo de respaldo: $BackupFile" }

# ── Directorio temporal privado (obligatorio antes de escribir SQL plano) ──────
$tempBase = [System.IO.Path]::GetTempPath()
$tempDir = Join-Path $tempBase ("gslb_restore_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
try { Protect-TempDir $tempDir } catch { Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue; throw "No se pudieron establecer ACL restrictivas en directorio temporal: $($_.Exception.Message)" }

$timestamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$decryptedSqlFile = Join-Path $tempDir "restore_${timestamp}.sql"

try {
    # 1. Leer y validar formato del archivo cifrado
    $data = [System.IO.File]::ReadAllBytes($BackupFile)
    if ($data.Length -lt 54) { throw 'Archivo de respaldo demasiado corto.' }
    $magic = [System.Text.Encoding]::ASCII.GetString($data, 0, 4)
    if ($magic -ne 'GSLB') { throw 'Formato de respaldo no reconocido (magic invalido).' }
    $version = [BitConverter]::ToInt16($data, 4)
    if ($version -ne 1) { throw "Version de respaldo no soportada: $version" }
    $saltLen = [BitConverter]::ToInt16($data, 6)
    if ($saltLen -lt 16 -or $saltLen -gt 64) { throw 'Longitud de sal invalida.' }
    $minLen = 8 + $saltLen + 16 + 32
    if ($data.Length -lt $minLen) { throw 'Archivo de respaldo truncado.' }

    $salt = New-Object byte[] $saltLen
    [System.Array]::Copy($data, 8, $salt, 0, $saltLen)

    $ivStart = 8 + $saltLen
    $iv = New-Object byte[] 16
    [System.Array]::Copy($data, $ivStart, $iv, 0, 16)

    $ctStart = $ivStart + 16
    $ctLen = $data.Length - $ctStart - 32
    $cipherText = New-Object byte[] $ctLen
    [System.Array]::Copy($data, $ctStart, $cipherText, 0, $ctLen)

    $storedHmac = New-Object byte[] 32
    [System.Array]::Copy($data, $data.Length - 32, $storedHmac, 0, 32)

    # 2. Derivar claves con PBKDF2-HMAC-SHA256 (criptografía de .NET)
    $passwordBytes = [System.Text.Encoding]::UTF8.GetBytes($Password)
    $kdf = [System.Security.Cryptography.Rfc2898DeriveBytes]::new($passwordBytes, $salt, $encIter, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $encKey = $kdf.GetBytes(32)
    $macKey = $kdf.GetBytes(32)

    # 3. Verificar HMAC-SHA256 ANTES de descifrar (integridad)
    $mac = [System.Security.Cryptography.HMACSHA256]::new($macKey)
    try {
        $mac.TransformBlock($iv,0,$iv.Length,$null,0) | Out-Null
        $mac.TransformFinalBlock($cipherText,0,$cipherText.Length) | Out-Null
        $computedHmac = $mac.Hash
    } finally { $mac.Dispose() }
    $hmacOk = $true
    for ($i = 0; $i -lt 32; $i++) { if ($storedHmac[$i] -ne $computedHmac[$i]) { $hmacOk = $false } }
    if (-not $hmacOk) {
        Write-Log "ERROR: HMAC no coincide. El archivo pudo ser alterado o la contrasena es incorrecta."
        throw 'Error de integridad: HMAC no coincide. Contraseña incorrecta o archivo alterado.'
    }

    # 4. Descifrar AES-256-CBC en memoria (.NET). No exponer clave/IV en args.
    $plain = Invoke-AesCbc -Key $encKey -Iv $iv -Data $cipherText -Encrypt $false
    [System.IO.File]::WriteAllBytes($decryptedSqlFile, $plain)

    # 5. Restaurar mediante el cliente mysql (stdin desde archivo temporal)
    $mysqlPwd = $env:MYSQL_PWD
    $mysqlPwdWasSet = Test-Path Env:MYSQL_PWD
    $explicitEmpty = $env:MYSQL_PWD_EXPLICIT_EMPTY -eq '1'
    if (-not $mysqlPwdWasSet -and -not $explicitEmpty -and $dotenv.ContainsKey('DB_PASSWORD') -and $dotenv['DB_PASSWORD']) { $env:MYSQL_PWD = $dotenv['DB_PASSWORD'] }
    $errFile = Join-Path $tempDir "mysql_err_${timestamp}.txt"
    try {
        Write-Log "INICIO: restauración de $DbName desde $BackupFile"
        Write-Host "Restaurando respaldo en $DbName ..." -ForegroundColor Cyan
        $mysqlArgs = @("-h", $DbHost, "-P", $Port, "-u", $User, $DbName)
        $p = Start-Process -FilePath $mysqlPath -ArgumentList $mysqlArgs `
            -RedirectStandardInput $decryptedSqlFile `
            -RedirectStandardError $errFile `
            -NoNewWindow -Wait -PassThru
        $restoreExitCode = $p.ExitCode
        if ($restoreExitCode -ne 0) {
            $errContent = if (Test-Path $errFile) { Get-Content $errFile -Raw } else { '' }
            throw "Fallo al restaurar la base de datos (codigo: $restoreExitCode). $errContent"
        }
    } finally {
        if ($mysqlPwdWasSet) { $env:MYSQL_PWD = $mysqlPwd }
        else { Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue }
    }

    Write-Log "Restauración completada exitosamente: $BackupFile"
    Write-Host "Restauración completada correctamente." -ForegroundColor Green
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    throw "Error al restaurar: $($_.Exception.Message)"
}
finally {
    # 6. Limpieza de archivos temporales SIEMPRE
    foreach ($f in @($decryptedSqlFile, $errFile)) {
        if ($f -and (Test-Path $f)) { Remove-Item $f -Force -ErrorAction SilentlyContinue }
    }
    if (Test-Path $tempDir) { Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue }
    if ($Password) { $Password = '' }
}
