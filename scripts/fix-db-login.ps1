<#
  Fixes "Login failed for user ..." on a PC where the backend cannot log in to SQL Server.

  Reads DB_SERVER / DB_INSTANCE / DB_NAME / DB_USER / DB_PASSWORD from ../.env, then using
  Windows Authentication:
    1. switches SQL Server to "SQL Server and Windows Authentication" mode (restarts the service)
    2. creates the SQL login (or resets its password to the one in .env), enables and unlocks it
    3. grants dbcreator, and db_owner on DB_NAME if that database already exists
    4. tests the login with the .env credentials

  Usage (PowerShell as Administrator, from the backend folder):
    powershell -ExecutionPolicy Bypass -File .\scripts\fix-db-login.ps1
#>
$ErrorActionPreference = 'Stop'

# ---- read .env ----
$envFile = Join-Path (Split-Path $PSScriptRoot -Parent) '.env'
if (-not (Test-Path $envFile)) { throw ".env not found at $envFile" }
$cfg = @{}
foreach ($line in Get-Content $envFile) {
  if ($line -match '^\s*([A-Z_]+)\s*=(.*)$') {
    $v = $Matches[2].Trim()
    if ($v -match '^"(.*)"$' -or $v -match "^'(.*)'$") { $v = $Matches[1] }
    $cfg[$Matches[1]] = $v
  }
}
$server = if ($cfg.DB_SERVER) { $cfg.DB_SERVER } else { 'localhost' }
if ($cfg.DB_INSTANCE -and $server -notmatch '\\') { $server = "$server\$($cfg.DB_INSTANCE)" }
$dbName = if ($cfg.DB_NAME) { $cfg.DB_NAME } else { 'WJCRM' }
$user   = $cfg.DB_USER
$pass   = $cfg.DB_PASSWORD
if (-not $user -or -not $pass) { throw 'DB_USER / DB_PASSWORD missing in .env' }
$instance = if ($server -match '\\(.+)$') { $Matches[1] } else { 'MSSQLSERVER' }
$service  = if ($instance -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { "MSSQL`$$instance" }
Write-Host "Server: $server   Database: $dbName   Login: $user"

# ---- find sqlcmd ----
$sqlcmd = (Get-Command sqlcmd -ErrorAction SilentlyContinue).Source
if (-not $sqlcmd) {
  $sqlcmd = Get-ChildItem 'C:\Program Files\Microsoft SQL Server\Client SDK\ODBC\*\Tools\Binn\SQLCMD.EXE' -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $sqlcmd) { throw 'sqlcmd not found. Install "Microsoft Command Line Utilities for SQL Server" or use SSMS.' }

function Invoke-Sql([string]$query) {
  $out = & $sqlcmd -S $server -E -C -b -h -1 -W -Q "SET NOCOUNT ON; $query" 2>&1
  if ($LASTEXITCODE -ne 0) { throw "SQL failed: $out" }
  return ($out | Out-String).Trim()
}

# ---- 1. authentication mode ----
$mode = Invoke-Sql "SELECT CAST(SERVERPROPERTY('IsIntegratedSecurityOnly') AS int)"
if ($mode -eq '1') {
  Write-Host 'Auth mode is Windows-only -> switching to mixed mode and restarting SQL Server...'
  Invoke-Sql "EXEC xp_instance_regwrite N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer', N'LoginMode', REG_DWORD, 2" | Out-Null
  Restart-Service -Name $service -Force
  Start-Sleep -Seconds 5
} else {
  Write-Host 'Auth mode: mixed (OK)'
}

# ---- 2/3. login + permissions ----
$u  = $user.Replace(']', ']]')
$p  = $pass.Replace("'", "''")
$db = $dbName.Replace(']', ']]')
Invoke-Sql @"
IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = N'$($user.Replace("'", "''"))')
  CREATE LOGIN [$u] WITH PASSWORD = N'$p', CHECK_POLICY = OFF, DEFAULT_DATABASE = [master];
ELSE
BEGIN
  ALTER LOGIN [$u] WITH CHECK_POLICY = OFF;
  ALTER LOGIN [$u] WITH PASSWORD = N'$p';
END
ALTER LOGIN [$u] ENABLE;
ALTER SERVER ROLE [dbcreator] ADD MEMBER [$u];
IF DB_ID(N'$($dbName.Replace("'", "''"))') IS NOT NULL
  EXEC (N'USE [$db];
    IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N''$($user.Replace("'", "''''"))'')
      CREATE USER [$u] FOR LOGIN [$u];
    ALTER ROLE [db_owner] ADD MEMBER [$u];');
"@ | Out-Null
Write-Host "Login '$user' created/updated with the .env password."

# ---- 4. test ----
$test = & $sqlcmd -S $server -U $user -P $pass -C -b -h -1 -W -Q "SET NOCOUNT ON; SELECT 'ok'" 2>&1
if ($LASTEXITCODE -eq 0) {
  Write-Host "SUCCESS: '$user' can log in. Now run: npm start" -ForegroundColor Green
} else {
  Write-Host "Login still fails: $test" -ForegroundColor Red
  exit 1
}
