#requires -Version 5.1
<#
.SINOPSIS
    Procedimiento seguro de migración Grand Sirenis Locker App a Hostinger (MariaDB).
.DESCRIPCIÓN
    Fases: backup cifrado autenticado, verificación de integridad, restore en base objetivo,
    verificación origen/destino, rollback. No usa db/seed.sql. No modifica datos reales
    salvo restore explícito autorizado sobre la base objetivo indicada.
.NOTAS
    - Credenciales solo por .env/env vars (MYSQL_ROOT_PWD, BACKUP_ENC_PWD); nunca por argumentos ni impresas.
    - La base real NO se toca en modo -DryRunSyntheticTest. Para base real: -AllowRealMigration con autorización.
#>
[CmdletBinding()]
param(
    [ValidateSet('backup','verify-backup','restore','verify','rollback','synthetic-test')]
    [string]$Action = 'synthetic-test',
    [string]$SourceDb = '',
    [string]$TargetDb = '',
    [string]$BackupFile = '',
    [string]$RootUser = 'root',
    [string]$AppUser = '',
    [switch]$AllowRealMigration,
    [switch]$CreateTargetIfMissing
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $root
function Read-DotEnv([string]$Path){ $v=@{}; if(Test-Path $Path){ Get-Content $Path | % { if($_ -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$'){ $v[$matches[1]]=$matches[2].Trim().Trim('"').Trim("'") } } }; $v }
$dotenv = Read-DotEnv (Join-Path $root '.env')
if(-not $SourceDb){ $SourceDb = if($dotenv.DB_NAME){$dotenv.DB_NAME}else{''} }
if(-not $AppUser){ $AppUser = if($dotenv.DB_USER){$dotenv.DB_USER}else{''} }
$BackupPassword = if($env:BACKUP_ENC_PWD){$env:BACKUP_ENC_PWD}elseif($dotenv.BACKUP_ENC_PWD){$dotenv.BACKUP_ENC_PWD}else{''}
$RootPassword = if($env:MYSQL_ROOT_PWD){$env:MYSQL_ROOT_PWD}elseif($dotenv.MYSQL_ROOT_PWD){$dotenv.MYSQL_ROOT_PWD}else{''}

$mysql = 'C:\xampp\mysql\bin\mysql.exe'; $mysqldump='C:\xampp\mysql\bin\mysqldump.exe'
if(-not (Test-Path $mysql)){ $mysql=(Get-Command mysql -ErrorAction Stop).Source }
if(-not (Test-Path $mysqldump)){ $mysqldump=(Get-Command mysqldump -ErrorAction Stop).Source }

function Assert-SafeDbName([string]$name,[string]$role){
    if([string]::IsNullOrWhiteSpace($name) -or $name -notmatch '^[A-Za-z0-9_]+$'){ throw "$role inválido." }
}
function Is-TestDb([string]$name){ return $name -match '_(test|e2e|migration|staging)$' }
function Invoke-MySql([string]$db,[string]$sql,[string]$u=$RootUser,[string]$p=$RootPassword){
    $prev=$env:MYSQL_PWD
    try { if($p){$env:MYSQL_PWD=$p}else{Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue}
        $args=@('-u',$u,'-N','-B'); if($db){$args+=@('-D',$db)}; $args+=@('-e',$sql)
        $out=& $mysql @args 2>&1; if($LASTEXITCODE -ne 0){ throw ($out -join ' ') }; @($out)
    } finally { if($null -ne $prev){$env:MYSQL_PWD=$prev}else{Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue} }
}
function Assert-RealAllowed([string]$target){
    if(Is-TestDb $target){ return }
    if(-not $AllowRealMigration){ throw "Destino '$target' parece real. Requiere autorización expresa: -AllowRealMigration." }
}
function Ensure-Target([string]$db){
    Assert-SafeDbName $db 'TargetDb'
    if(-not $CreateTargetIfMissing){ return }
    Invoke-MySql '' "CREATE DATABASE IF NOT EXISTS ``$db`` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci" | Out-Null
}
function New-Backup([string]$db,[string]$u=$RootUser,[string]$p=$RootPassword){
    Assert-SafeDbName $db 'SourceDb'
    if(-not $BackupPassword -or $BackupPassword.Length -lt 8){ throw 'Falta BACKUP_ENC_PWD (mín 8).' }
    $args = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $root 'scripts\backup-database.ps1'),'-DbName',$db,'-User',$u)
    $prev=$env:MYSQL_PWD; $prevSet = Test-Path Env:MYSQL_PWD
    $prevEmpty=$env:MYSQL_PWD_EXPLICIT_EMPTY; $prevEmptySet=Test-Path Env:MYSQL_PWD_EXPLICIT_EMPTY
    $prevBkp=$env:BACKUP_ENC_PWD; $prevBkpSet=Test-Path Env:BACKUP_ENC_PWD
    try {
        if([string]::IsNullOrEmpty($p)){ Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue; $env:MYSQL_PWD_EXPLICIT_EMPTY='1' }
        else { $env:MYSQL_PWD = "$p"; Remove-Item Env:MYSQL_PWD_EXPLICIT_EMPTY -ErrorAction SilentlyContinue }
        $env:BACKUP_ENC_PWD = $BackupPassword
        $out = & powershell @args 2>&1
    } finally {
        if($prevBkpSet){$env:BACKUP_ENC_PWD=$prevBkp}else{Remove-Item Env:BACKUP_ENC_PWD -ErrorAction SilentlyContinue}
        if($prevSet){$env:MYSQL_PWD=$prev}else{Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue}
        if($prevEmptySet){$env:MYSQL_PWD_EXPLICIT_EMPTY=$prevEmpty}else{Remove-Item Env:MYSQL_PWD_EXPLICIT_EMPTY -ErrorAction SilentlyContinue}
    }
    if($LASTEXITCODE -ne 0){ throw ($out -join "`n") }
    $text = (@($out) | ForEach-Object { "$_" }) -join "`n"
    $m = [regex]::Match($text, '([A-Za-z]:\\[^\r\n]*?\.sql\.enc)')
    if($m.Success){ return $m.Groups[1].Value.Trim() }
    throw "No se pudo identificar archivo .enc generado. Salida: $text"
}
function Get-BackupIter(){ $i = if($env:BACKUP_ENC_ITER){[int]$env:BACKUP_ENC_ITER}elseif($dotenv.BACKUP_ENC_ITER){[int]$dotenv.BACKUP_ENC_ITER}else{100000}; if($i -lt 10000){100000}else{$i} }
function Test-Backup([string]$file){
    if([string]::IsNullOrWhiteSpace($file)){ throw 'BackupFile vacío.' }
    if(-not (Test-Path -LiteralPath $file)){ throw "Backup no existe: $file" }
    if(-not $BackupPassword){ throw 'Falta BACKUP_ENC_PWD para verificación.' }
    # Verificación solo lectura: formato+estructura+tamaños+HMAC; sin MySQL, sin restauración, sin SQL temporal.
    $bytes=[IO.File]::ReadAllBytes($file)
    if($bytes.Length -lt 54){ throw 'Backup truncado o inválido.' }
    if([Text.Encoding]::ASCII.GetString($bytes,0,4) -ne 'GSLB'){ throw 'Formato de backup inválido.' }
    $ver=[BitConverter]::ToInt16($bytes,4); if($ver -ne 1){ throw 'Versión de backup no soportada.' }
    $saltLen=[BitConverter]::ToInt16($bytes,6)
    if($saltLen -le 0){ throw 'Backup inválido: salt.' }
    $minLen = 8 + $saltLen + 16 + 1 + 32
    if($bytes.Length -lt $minLen){ throw 'Backup truncado o inválido.' }
    $salt=New-Object byte[] $saltLen; [Array]::Copy($bytes,8,$salt,0,$saltLen)
    $iv=New-Object byte[] 16; [Array]::Copy($bytes,8+$saltLen,$iv,0,16)
    $ctLen=$bytes.Length-(8+$saltLen+16+32)
    if($ctLen -le 0){ throw 'Backup truncado o inválido.' }
    $ct=New-Object byte[] $ctLen; [Array]::Copy($bytes,8+$saltLen+16,$ct,0,$ctLen)
    $stored=New-Object byte[] 32; [Array]::Copy($bytes,$bytes.Length-32,$stored,0,32)
    $iter = Get-BackupIter
    $kdf=[Security.Cryptography.Rfc2898DeriveBytes]::new([Text.Encoding]::UTF8.GetBytes($BackupPassword),$salt,$iter,[Security.Cryptography.HashAlgorithmName]::SHA256)
    $null=$kdf.GetBytes(32); $macKey=$kdf.GetBytes(32)
    $hmac=[Security.Cryptography.HMACSHA256]::new($macKey)
    try { $hmac.TransformBlock($iv,0,$iv.Length,$null,0)|Out-Null; $hmac.TransformFinalBlock($ct,0,$ct.Length)|Out-Null; $h=$hmac.Hash } finally { $hmac.Dispose(); $kdf.Dispose() }
    $diff=0; for($i=0;$i -lt 32;$i++){ $diff = $diff -bor ($h[$i] -bxor $stored[$i]) }
    if($diff -ne 0){ throw 'HMAC inválido: contraseña incorrecta o archivo alterado.' }
    Write-Host "OK: backup verificado (formato+HMAC): $file" -ForegroundColor Green
}
function Restore-Backup([string]$file,[string]$target,[string]$u=$RootUser,[string]$p=$RootPassword){
    Assert-SafeDbName $target 'TargetDb'; Assert-RealAllowed $target; Ensure-Target $target
    if(-not $BackupPassword){ throw 'Falta BACKUP_ENC_PWD.' }
    $args = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $root 'scripts\restore-database.ps1'),'-BackupFile',$file,'-DbName',$target,'-DbHost','127.0.0.1','-Port','3306','-User',$u,'-AllowRealRestore','-ConfirmTargetDbName',$target)
    $prev=$env:MYSQL_PWD; $prevSet = Test-Path Env:MYSQL_PWD
    $prevEmpty=$env:MYSQL_PWD_EXPLICIT_EMPTY; $prevEmptySet=Test-Path Env:MYSQL_PWD_EXPLICIT_EMPTY
    $prevBkp=$env:BACKUP_ENC_PWD; $prevBkpSet=Test-Path Env:BACKUP_ENC_PWD
    $prevAllow=$env:GSL_ALLOW_REAL_RESTORE; $prevAllowSet=Test-Path Env:GSL_ALLOW_REAL_RESTORE
    try {
        if([string]::IsNullOrEmpty($p)){ Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue; $env:MYSQL_PWD_EXPLICIT_EMPTY='1' }
        else { $env:MYSQL_PWD = "$p"; Remove-Item Env:MYSQL_PWD_EXPLICIT_EMPTY -ErrorAction SilentlyContinue }
        $env:BACKUP_ENC_PWD = $BackupPassword
        if(-not (Is-TestDb $target)){ $env:GSL_ALLOW_REAL_RESTORE = '1' }
        & powershell @args
    } finally {
        if($prevAllowSet){$env:GSL_ALLOW_REAL_RESTORE=$prevAllow}else{Remove-Item Env:GSL_ALLOW_REAL_RESTORE -ErrorAction SilentlyContinue}
        if($prevBkpSet){$env:BACKUP_ENC_PWD=$prevBkp}else{Remove-Item Env:BACKUP_ENC_PWD -ErrorAction SilentlyContinue}
        if($prevSet){$env:MYSQL_PWD=$prev}else{Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue}
        if($prevEmptySet){$env:MYSQL_PWD_EXPLICIT_EMPTY=$prevEmpty}else{Remove-Item Env:MYSQL_PWD_EXPLICIT_EMPTY -ErrorAction SilentlyContinue}
    }
    if($LASTEXITCODE -ne 0){ throw 'Fallo restore.' }
}
function Verify-Migration([string]$src,[string]$dst){
    $vArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $root 'scripts\verify-migration.ps1'),'-SourceDb',$src,'-TargetDb',$dst,'-RootUser',$RootUser)
    $prevRoot=$env:MYSQL_ROOT_PWD; $prevRootSet=Test-Path Env:MYSQL_ROOT_PWD
    try {
        if([string]::IsNullOrEmpty($RootPassword)){ Remove-Item Env:MYSQL_ROOT_PWD -ErrorAction SilentlyContinue }
        else { $env:MYSQL_ROOT_PWD = "$RootPassword" }
        & powershell @vArgs
    } finally {
        if($prevRootSet){$env:MYSQL_ROOT_PWD=$prevRoot}else{Remove-Item Env:MYSQL_ROOT_PWD -ErrorAction SilentlyContinue}
    }
    if($LASTEXITCODE -ne 0){ throw 'Verificación de migración falló.' }
}
function Invoke-Rollback([string]$target,[string]$rollbackBackup){
    Assert-RealAllowed $target
    if(-not $rollbackBackup){ throw 'Rollback requiere -BackupFile con respaldo pre-migración del destino.' }
    Test-Backup $rollbackBackup
    Restore-Backup $rollbackBackup $target
    Write-Host "OK: rollback restaurado en $target" -ForegroundColor Green
}
function Synthetic-Test {
    $tag = [guid]::NewGuid().ToString('N').Substring(0,8)
    $src = "gsl_mig_src_${tag}_test"; $dst = "gsl_mig_dst_${tag}_test"
    $dbNameLocal = if ($dotenv.ContainsKey('DB_NAME') -and $dotenv['DB_NAME']) { $dotenv['DB_NAME'] } else { '' }
    if ($dbNameLocal -and (($src -ieq $dbNameLocal) -or ($dst -ieq $dbNameLocal))) { throw 'Nombre sintético bloqueado: coincide con DB_NAME local.' }
    Write-Host '== Synthetic migration test ==' -ForegroundColor Cyan
    Write-Host 'STAGE:create-src'
    # build source from schema+migrations+synthetic data (nombres únicos por ejecución)
    $createdDbs = @()
    $exists = (& $mysql -u $RootUser -N -e "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$src'" 2>&1).Trim()
    if ($exists -eq 0) { Invoke-MySql '' "CREATE DATABASE ``$src`` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci" | Out-Null; $createdDbs += $src }
    cmd /c "`"$mysql`" -u $RootUser $src < `"$root\db\schema.sql`"" | Out-Null
    Get-ChildItem (Join-Path $root 'db\migrations') -Filter *.sql | Sort Name | % { cmd /c "`"$mysql`" -u $RootUser $src < `"$($_.FullName)`"" | Out-Null }
    $seed = @('SET NAMES utf8mb4;')
    for($b=1;$b -le 13;$b++){ for($n=1;$n -le 12;$n++){ $id='{0}-{1:00}' -f $b,$n; $seed += "INSERT INTO lockers(id,block_no,locker_no,status) VALUES('$id',$b,$n,'Disponible');" } }
    $seed += "INSERT INTO users(username,display_name,password_hash,role,active,session_version) VALUES('admin.test','Admin Test','`$2y`$10`$abcdefghijklmnopqrstuvABCDEFGHIJKLMNOPQRSTUVWX0123456789ab','administrador',1,1);"
    $seed += "INSERT INTO users(username,display_name,password_hash,role,active,session_version) VALUES('oper.test','Oper Test','`$2y`$10`$abcdefghijklmnopqrstuvABCDEFGHIJKLMNOPQRSTUVWX0123456789ab','operador',1,1);"
    $seed += "UPDATE lockers SET status='Asignado',person_name='Sintético A',department='QA',supervisor='SUP',condition_label='Bueno',assigned_date='2026-01-01',delivered_by='Admin',document='DOC1',phone='0001' WHERE id='1-01';"
    $seed += "INSERT INTO movements(action_name,locker_id,person_name,actor_id,actor_name,detail,snapshot_before,snapshot_after) VALUES('Asignación','1-01','Sintético A',1,'Admin Test','seed','{}','{}');"
    $tmpBase = if($env:TEMP){$env:TEMP}else{[IO.Path]::GetTempPath()}
    $sf = Join-Path $tmpBase ("gsl_mig_seed_"+[guid]::NewGuid().ToString('N')+'.sql')
    if([string]::IsNullOrWhiteSpace($sf)){ throw 'Ruta temporal vacía para seed.' }
    [IO.File]::WriteAllLines($sf,$seed,[Text.UTF8Encoding]::new($false))
    cmd /c "`"$mysql`" -u $RootUser $src < `"$sf`"" | Out-Null
    if(Test-Path -LiteralPath $sf){ Remove-Item -LiteralPath $sf -Force }

    Write-Host 'STAGE:backup'
    # Local XAMPP default: root without password. Use explicit env-provided creds when set.
    $bkUser = 'root'; $bkPass = if($env:MIGRATION_DB_PASSWORD){$env:MIGRATION_DB_PASSWORD}elseif($RootPassword){$RootPassword}else{''}
    $bk = New-Backup $src $bkUser $bkPass
    Write-Host 'STAGE:verify-backup'
    Test-Backup $bk
    Write-Host 'STAGE:restore'
    $exists = (& $mysql -u $RootUser -N -e "SELECT COUNT(*) FROM information_schema.SCHEMATA WHERE SCHEMA_NAME='$dst'" 2>&1).Trim()
    if ($exists -eq 0) { Invoke-MySql '' "CREATE DATABASE ``$dst`` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci" | Out-Null; $createdDbs += $dst }
    try {
    Restore-Backup $bk $dst $bkUser $bkPass
    Write-Host 'STAGE:verify'
    Verify-Migration $src $dst

    # rollback test: damage target then restore pre-migration backup (same backup here as rollback demo)
    Write-Host 'STAGE:rollback-sim'
    Invoke-MySql $dst "INSERT INTO movements(action_name,locker_id,person_name,actor_id,actor_name,detail,snapshot_before,snapshot_after) VALUES('Prueba','1-01','Sintético A',1,'Admin Test','drift','{}','{}');" | Out-Null
    Restore-Backup $bk $dst $bkUser $bkPass
    Verify-Migration $src $dst
    Write-Host "SYNTHETIC TEST OK. Backup=$bk" -ForegroundColor Green
    } finally {
        foreach ($db in $createdDbs) { Invoke-MySql '' "DROP DATABASE IF EXISTS ``$db``" | Out-Null }
    }
}

try {
    switch($Action){
        'backup' { if(-not $SourceDb){throw 'SourceDb requerido'}; $b=New-Backup $SourceDb $RootUser $RootPassword; Write-Host "BACKUP: $b" }
        'verify-backup' { if(-not $BackupFile){throw 'BackupFile requerido'}; Test-Backup $BackupFile }
        'restore' { if(-not $TargetDb -or -not $BackupFile){throw 'TargetDb y BackupFile requeridos'}; Restore-Backup $BackupFile $TargetDb $RootUser $RootPassword; Write-Host 'RESTORE OK' }
        'verify' { if(-not $SourceDb -or -not $TargetDb){throw 'SourceDb y TargetDb requeridos'}; Verify-Migration $SourceDb $TargetDb }
        'rollback' { if(-not $TargetDb -or -not $BackupFile){throw 'TargetDb y BackupFile requeridos'}; Invoke-Rollback $TargetDb $BackupFile }
        'synthetic-test' { Synthetic-Test }
    }
} finally {
    if($RootPassword){ $RootPassword = '' }
    if($BackupPassword){ $BackupPassword = '' }
}