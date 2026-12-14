$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)

if ([string]::IsNullOrWhiteSpace($env:OPENAI_API_KEY) -and -not ($args -contains '--dry-run')) {
  Write-Error 'OPENAI_API_KEY is missing. Set it only in the current process.'
}

node "$PSScriptRoot\r216_curator_model_comparison.mjs" @args
