param(
  [string]$OutputDirectory = 'D:\aeterna_backups',
  [string]$DatabaseUrlEnvironmentVariable = 'AETERNA_DATABASE_URL'
)

$ErrorActionPreference = 'Stop'
$pgDump = Get-Command pg_dump -ErrorAction SilentlyContinue
if (-not $pgDump) { throw 'pg_dump is not installed. Install the official PostgreSQL/Supabase CLI tooling before running this script.' }
$databaseUrl = [Environment]::GetEnvironmentVariable($DatabaseUrlEnvironmentVariable, 'Process')
if (-not $databaseUrl) { throw "Database connection URL is required in process environment variable $DatabaseUrlEnvironmentVariable; a Management API PAT is not a PostgreSQL connection credential." }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$dir = Join-Path $OutputDirectory "postgres-m2.1c-$stamp"
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$dump = Join-Path $dir 'aeterna.dump'
& $pgDump.Source --format=custom --file=$dump --dbname=$databaseUrl --no-password --verbose
if ($LASTEXITCODE -ne 0) { throw "pg_dump failed with exit code $LASTEXITCODE" }
$hash = (Get-FileHash -LiteralPath $dump -Algorithm SHA256).Hash.ToLowerInvariant()
@{created_at=(Get-Date).ToUniversalTime().ToString('o'); format='pg_dump custom'; sha256=$hash; dump=$dump} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'summary.json') -Encoding UTF8
Write-Output "postgres_backup_dir=$dir sha256=$hash"
