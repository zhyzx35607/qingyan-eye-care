param([switch]$Lan,[switch]$NoBrowser)
$ErrorActionPreference='Stop'
$projectRoot=Split-Path $PSScriptRoot -Parent
$pythonPath=Join-Path $projectRoot '.venv\Scripts\python.exe'
$webRoot=Join-Path $projectRoot 'app\build\web'
$runRoot=Join-Path $projectRoot '.run'
if(!(Test-Path -LiteralPath $pythonPath) -or !(Test-Path -LiteralPath (Join-Path $webRoot 'index.html'))) { & (Join-Path $PSScriptRoot 'setup.ps1'); if($LASTEXITCODE){throw 'Setup failed.'} }
New-Item -ItemType Directory -Path $runRoot -Force | Out-Null
$bindAddress=if($Lan){'0.0.0.0'}else{'127.0.0.1'}
$healthy=$false
try {$h=Invoke-RestMethod 'http://127.0.0.1:8765/api/health' -TimeoutSec 2; $healthy=($h.status -eq 'ok' -and $null -ne $h.ai_configured)}catch{}
if(!$healthy){
  $backendProcess=Start-Process -FilePath $pythonPath -ArgumentList @('-m','uvicorn','main:app','--host',$bindAddress,'--port','8765') -WorkingDirectory (Join-Path $projectRoot 'server') -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $runRoot 'server.log') -RedirectStandardError (Join-Path $runRoot 'server-error.log')
  $backendProcess.Id | Set-Content (Join-Path $runRoot 'server.pid')
  for($i=0;$i -lt 30;$i++) {Start-Sleep -Milliseconds 500; try {$h=Invoke-RestMethod 'http://127.0.0.1:8765/api/health' -TimeoutSec 1; if($h.status -eq 'ok'){$healthy=$true;break}}catch{}; if($backendProcess.HasExited){break}}
  if(!$healthy){throw 'Backend did not start. Inspect .run\server-error.log.'}
}
$webReady=$false
try {$webReady=(Invoke-WebRequest 'http://127.0.0.1:5180' -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200}catch{}
if(!$webReady){
  $webProcess=Start-Process -FilePath $pythonPath -ArgumentList @('-m','http.server','5180','--bind','127.0.0.1') -WorkingDirectory $webRoot -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $runRoot 'web.log') -RedirectStandardError (Join-Path $runRoot 'web-error.log')
  $webProcess.Id | Set-Content (Join-Path $runRoot 'web.pid')
  for($i=0;$i -lt 20;$i++){Start-Sleep -Milliseconds 250;try {$webReady=(Invoke-WebRequest 'http://127.0.0.1:5180' -UseBasicParsing -TimeoutSec 1).StatusCode -eq 200;if($webReady){break}}catch{}}
  if(!$webReady){throw 'Web server did not start. Inspect .run\web-error.log.'}
}
Write-Host 'Qingyan: http://127.0.0.1:5180' -ForegroundColor Green
Write-Host 'API docs: http://127.0.0.1:8765/docs'
Write-Host 'Demo account: student / Demo@2026'
if(!$NoBrowser){Start-Process 'http://127.0.0.1:5180'}
