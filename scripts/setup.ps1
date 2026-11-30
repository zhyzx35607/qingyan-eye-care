param([switch]$SkipWeb)
$ErrorActionPreference='Stop'
$projectRoot=Split-Path $PSScriptRoot -Parent
$pythonPath=Join-Path $projectRoot '.venv\Scripts\python.exe'
if (!(Test-Path -LiteralPath $pythonPath)) { python -m venv (Join-Path $projectRoot '.venv'); if($LASTEXITCODE){throw 'Python 3.12+ is required.'} }
& $pythonPath -m pip install -r (Join-Path $projectRoot 'server\requirements-lock.txt')
if($LASTEXITCODE){throw 'Python dependencies could not be installed.'}
& $pythonPath -m pip install ruff==0.17.6
if($LASTEXITCODE){throw 'Ruff could not be installed.'}
Push-Location (Join-Path $projectRoot 'app')
try {
  flutter pub get
  if($LASTEXITCODE){throw 'Flutter dependencies could not be installed.'}
  if(!$SkipWeb){flutter build web --release --no-wasm-dry-run; if($LASTEXITCODE){throw 'Web build failed.'}}
} finally {Pop-Location}
Write-Host 'Setup complete. Run scripts\start.ps1.' -ForegroundColor Green
