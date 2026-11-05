$ErrorActionPreference='Stop'
$projectRoot=Split-Path $PSScriptRoot -Parent
Push-Location (Join-Path $projectRoot 'server')
try {& (Join-Path $projectRoot '.venv\Scripts\python.exe') -m pytest -q; if($LASTEXITCODE){throw 'Backend tests failed.'}} finally {Pop-Location}
Push-Location (Join-Path $projectRoot 'app')
try {
  flutter analyze; if($LASTEXITCODE){throw 'Static analysis failed.'}
  flutter test; if($LASTEXITCODE){throw 'Flutter tests failed.'}
} finally {Pop-Location}
Write-Host 'All checks passed.' -ForegroundColor Green
