# Deploys only the Cloud Functions listed in functions/deploy-allowlist.json.
#
# Never run a bare `firebase deploy --only functions`: it deploys every export
# of index.js, including role and business functions that are not safe yet,
# and it deletes deployed functions that index.js no longer exports.
#
# Usage (from anywhere):  powershell -File firebase/deploy-functions.ps1
#            dry run:     powershell -File firebase/deploy-functions.ps1 -DryRun
param([switch]$DryRun)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

$list = (Get-Content -Raw -Encoding UTF8 'functions/deploy-allowlist.json' | ConvertFrom-Json).functions
if (-not $list -or $list.Count -eq 0) { throw 'deploy-allowlist.json lists no functions.' }

# Fail before deploying if a listed function is not exported by index.js.
Push-Location functions
node --test deploy_allowlist.test.js
if ($LASTEXITCODE -ne 0) { Pop-Location; throw 'Allowlist test failed; nothing was deployed.' }
Pop-Location

# firebase.json names the codebase, so filters must be functions:<codebase>:<name>.
$codebase = ((Get-Content -Raw 'firebase.json' | ConvertFrom-Json).functions | Select-Object -First 1).codebase
if (-not $codebase) { $codebase = 'default' }
$only = ($list | ForEach-Object { "functions:${codebase}:$_" }) -join ','
Write-Host "Deploying: $($list -join ', ')" -ForegroundColor Cyan
if ($DryRun) {
  firebase deploy --only $only --project oneway-f665d --dry-run
} else {
  firebase deploy --only $only --project oneway-f665d
}
