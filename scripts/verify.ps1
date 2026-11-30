$ErrorActionPreference='Stop'
$projectRoot=Split-Path $PSScriptRoot -Parent
Push-Location $projectRoot
try {
  & (Join-Path $projectRoot '.venv\Scripts\ruff.exe') check server; if($LASTEXITCODE){throw 'Ruff check failed.'}
  & (Join-Path $projectRoot '.venv\Scripts\python.exe') -m pytest -q; if($LASTEXITCODE){throw 'Backend tests failed.'}
  & (Join-Path $projectRoot '.venv\Scripts\python.exe') -m server.benchmarks.run_qc_eval; if($LASTEXITCODE){throw 'EMR QC benchmark failed.'}
} finally {Pop-Location}
Push-Location (Join-Path $projectRoot 'app')
try {
  flutter analyze; if($LASTEXITCODE){throw 'Static analysis failed.'}
  flutter test; if($LASTEXITCODE){throw 'Flutter tests failed.'}
  flutter build web --release --no-wasm-dry-run; if($LASTEXITCODE){throw 'Flutter Web release build failed.'}
} finally {Pop-Location}
Write-Host 'All checks passed.' -ForegroundColor Green
