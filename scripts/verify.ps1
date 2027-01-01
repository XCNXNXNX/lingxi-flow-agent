$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
node --test tests/agent-v2.test.mjs tests/project-smoke.test.mjs
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
