$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)

if ([string]::IsNullOrWhiteSpace($env:OPENAI_API_KEY)) {
  Write-Error 'OPENAI_API_KEY is missing. Set it only in the current process and rerun.'
}

node "$PSScriptRoot\r215_curator_tripla_local.js"
