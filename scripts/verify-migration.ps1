#requires -Version 5.1
<#
.SINOPSIS
    Verifica integridad de migración MySQL/MariaDB comparando origen y destino.
.DESCRIPCIÓN
    Compara conteos, checksums agregados, índices, triggers, FK y coherencia de estado.
    No imprime datos personales (nombres, documentos, teléfonos, contraseñas).
.NOTAS
    Solo lectura. Requiere mysql.exe y acceso a ambas bases.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SourceDb,
    [Parameter(Mandatory=$true)][string]$TargetDb,
    [string]$DbHost = '',
    [int]$Port = 0,
    [string]$User = '',
    [string]$RootUser = 'root'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
function Read-DotEnv([string]$Path) {
    $v=@{}; if(Test-Path $Path){ Get-Content $Path | ForEach-Object { if($_ -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$'){ $v[$matches[1]]=$matches[2].Trim().Trim('"').Trim("'") } } }; return $v
}
$dotenv = Read-DotEnv (Join-Path $root '.env')
if(-not $DbHost){ $DbHost = if($dotenv.DB_HOST){$dotenv.DB_HOST}else{'127.0.0.1'} }
if($Port -le 0){ $Port = if($dotenv.DB_PORT){[int]$dotenv.DB_PORT}else{3306} }
if(-not $User){ $User = if($dotenv.DB_USER){$dotenv.DB_USER}else{'root'} }
$Password = if($env:DB_PASSWORD){$env:DB_PASSWORD}elseif($dotenv.DB_PASSWORD){$dotenv.DB_PASSWORD}else{''}
$RootPassword = if($env:MYSQL_ROOT_PWD){$env:MYSQL_ROOT_PWD}elseif($dotenv.MYSQL_ROOT_PWD){$dotenv.MYSQL_ROOT_PWD}else{''}

$mysql = 'C:\xampp\mysql\bin\mysql.exe'
if(-not (Test-Path $mysql)){ $mysql = (Get-Command mysql -ErrorAction Stop).Source }

function Invoke-MySql([string]$db,[string]$sql,[string]$u,[string]$p){
    $prev=$env:MYSQL_PWD
    try {
        if($p){ $env:MYSQL_PWD=$p } else { Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue }
        $out = & $mysql -h $DbHost -P $Port -u $u -N -B -D $db -e $sql 2>&1
        if($LASTEXITCODE -ne 0){ throw "MySQL error: $($out -join ' ')" }
        return @($out | ForEach-Object { "$_" })
    } finally { if($null -ne $prev){$env:MYSQL_PWD=$prev}else{Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue} }
}

$failures = New-Object System.Collections.Generic.List[string]
$checks = New-Object System.Collections.Generic.List[string]
function Check([string]$name,[scriptblock]$sb){
    try { & $sb; $checks.Add("OK: $name"); Write-Host "OK: $name" -ForegroundColor Green }
    catch { $msg = $_.Exception.Message; $checks.Add("FAIL: $name - $msg"); $failures.Add("$name - $msg"); Write-Host "FAIL: $name - $msg" -ForegroundColor Red }
}

$tables = @('users','lockers','movements')
foreach($t in $tables){
    Check "count $t" {
        $s = (Invoke-MySql $SourceDb "SELECT COUNT(*) FROM $t" $RootUser $RootPassword)[0]
        $d = (Invoke-MySql $TargetDb "SELECT COUNT(*) FROM $t" $RootUser $RootPassword)[0]
        if("$s" -ne "$d"){ throw "source=$s target=$d" }
    }
}

Check "users ids checksum" {
    $s = (Invoke-MySql $SourceDb "SELECT COUNT(*),COALESCE(SUM(id),0),COALESCE(SUM(session_version),0),COALESCE(SUM(active),0) FROM users" $RootUser $RootPassword)[0]
    $d = (Invoke-MySql $TargetDb "SELECT COUNT(*),COALESCE(SUM(id),0),COALESCE(SUM(session_version),0),COALESCE(SUM(active),0) FROM users" $RootUser $RootPassword)[0]
    if($s -ne $d){ throw "mismatch" }
}
Check "lockers status distribution" {
    $s = @(Invoke-MySql $SourceDb "SELECT status,COUNT(*) FROM lockers GROUP BY status ORDER BY status" $RootUser $RootPassword) -join '|'
    $d = @(Invoke-MySql $TargetDb "SELECT status,COUNT(*) FROM lockers GROUP BY status ORDER BY status" $RootUser $RootPassword) -join '|'
    if($s -ne $d){ throw "mismatch" }
}
Check "lockers assigned coherence" {
    $q = "SELECT SUM(CASE WHEN status='Asignado' AND (person_name IS NULL OR person_name='') THEN 1 ELSE 0 END), SUM(CASE WHEN status<>'Asignado' AND status NOT IN ('Ocupado','Revisión') AND (person_name IS NOT NULL OR document IS NOT NULL OR phone IS NOT NULL OR department IS NOT NULL OR supervisor IS NOT NULL OR condition_label IS NOT NULL OR assigned_date IS NOT NULL) THEN 1 ELSE 0 END) FROM lockers"
    $s = (Invoke-MySql $SourceDb $q $RootUser $RootPassword)[0]
    $d = (Invoke-MySql $TargetDb $q $RootUser $RootPassword)[0]
    if($s -ne $d){ throw "mismatch" }
}
Check "movements max/id checksum" {
    $s = (Invoke-MySql $SourceDb "SELECT COALESCE(MAX(id),0),COUNT(*),COALESCE(SUM(actor_id),0) FROM movements" $RootUser $RootPassword)[0]
    $d = (Invoke-MySql $TargetDb "SELECT COALESCE(MAX(id),0),COUNT(*),COALESCE(SUM(actor_id),0) FROM movements" $RootUser $RootPassword)[0]
    if($s -ne $d){ throw "mismatch" }
}
Check "movements fk actor exists in users" {
    $s = (Invoke-MySql $SourceDb "SELECT COUNT(*) FROM movements m LEFT JOIN users u ON u.id=m.actor_id WHERE u.id IS NULL" $RootUser $RootPassword)[0]
    $d = (Invoke-MySql $TargetDb "SELECT COUNT(*) FROM movements m LEFT JOIN users u ON u.id=m.actor_id WHERE u.id IS NULL" $RootUser $RootPassword)[0]
    if($s -ne '0' -or $d -ne '0'){ throw "orphan movements source=$s target=$d" }
}
Check "triggers present" {
    $expected = @('trg_lockers_coherence_insert','trg_lockers_coherence_update','trg_movements_block_delete','trg_movements_block_update')
    $d = @(Invoke-MySql $TargetDb "SELECT TRIGGER_NAME FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA=DATABASE() ORDER BY TRIGGER_NAME" $RootUser $RootPassword | Where-Object { $_ -and $_ -notmatch 'Warning' })
    foreach($e in $expected){ if($d -notcontains $e){ throw "missing $e" } }
}
Check "fk movements->users present" {
    $d = (Invoke-MySql $TargetDb "SELECT COUNT(*) FROM information_schema.KEY_COLUMN_USAGE WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='movements' AND REFERENCED_TABLE_NAME='users'" $RootUser $RootPassword)[0]
    if("$d" -lt '1'){ throw "missing FK" }
}
Check "required indexes present" {
    $idx = @(Invoke-MySql $TargetDb "SELECT CONCAT(TABLE_NAME,'.',INDEX_NAME) FROM information_schema.STATISTICS WHERE TABLE_SCHEMA=DATABASE() GROUP BY TABLE_NAME,INDEX_NAME" $RootUser $RootPassword)
    foreach($need in @('lockers.idx_status','lockers.idx_block','lockers.idx_person','lockers.uk_block_locker','movements.idx_created','movements.idx_locker','movements.idx_movements_person')){
        if($idx -notcontains $need){ throw "missing $need" }
    }
}
Check "no seed/admin recreation side effects (users unchanged count)" {
    $s = (Invoke-MySql $SourceDb "SELECT COUNT(*) FROM users" $RootUser $RootPassword)[0]
    $d = (Invoke-MySql $TargetDb "SELECT COUNT(*) FROM users" $RootUser $RootPassword)[0]
    if($s -ne $d){ throw "user count changed" }
}

$result = [ordered]@{
    source=$SourceDb; target=$TargetDb; ok=($failures.Count -eq 0);
    failures=@($failures); checks=@($checks); timestamp=(Get-Date -Format o)
}
$reportDir = Join-Path $root 'storage\backups\migration-reports'
New-Item -ItemType Directory -Force -Path $reportDir | Out-Null
$reportPath = Join-Path $reportDir ("verify_{0}_to_{1}_{2}.json" -f $SourceDb,$TargetDb,(Get-Date -Format 'yyyyMMdd_HHmmss'))
$result | ConvertTo-Json -Depth 6 | Set-Content -Path $reportPath -Encoding UTF8
Write-Host "REPORT: $reportPath"
if($Password){ $Password = '' }
if($RootPassword){ $RootPassword = '' }
if($failures.Count -gt 0){ exit 1 } else { exit 0 }