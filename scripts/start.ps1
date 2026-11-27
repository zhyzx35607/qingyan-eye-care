param([switch]$Lan,[switch]$NoBrowser,[ValidateRange(1024,65535)][int]$ApiPort=8765,[ValidateRange(1024,65535)][int]$WebPort=5180)
$ErrorActionPreference='Stop'
$projectRoot=Split-Path $PSScriptRoot -Parent
$pythonPath=Join-Path $projectRoot '.venv\Scripts\python.exe'
$webRoot=Join-Path $projectRoot 'app\build\web'
$runRoot=Join-Path $projectRoot '.run'
if(!(Test-Path -LiteralPath $pythonPath) -or !(Test-Path -LiteralPath (Join-Path $webRoot 'index.html'))) { & (Join-Path $PSScriptRoot 'setup.ps1'); if($LASTEXITCODE){throw 'Setup failed.'} }
New-Item -ItemType Directory -Path $runRoot -Force | Out-Null
$bindAddress=if($Lan){'0.0.0.0'}else{'127.0.0.1'}
$healthy=$false
try {$h=Invoke-RestMethod "http://127.0.0.1:$ApiPort/api/health" -TimeoutSec 2; $healthy=($h.status -eq 'ok' -and $null -ne $h.ai_configured)}catch{}
if(!$healthy){
  if(Get-NetTCPConnection -LocalPort $ApiPort -State Listen -ErrorAction SilentlyContinue){throw "Port $ApiPort is occupied by another service. Choose -ApiPort with a free port."}
  $backendProcess=Start-Process -FilePath $pythonPath -ArgumentList @('-m','uvicorn','main:app','--host',$bindAddress,'--port',"$ApiPort") -WorkingDirectory (Join-Path $projectRoot 'server') -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $runRoot 'server.log') -RedirectStandardError (Join-Path $runRoot 'server-error.log')
  $backendProcess.Id | Set-Content (Join-Path $runRoot 'server.pid')
  for($i=0;$i -lt 30;$i++) {Start-Sleep -Milliseconds 500; try {$h=Invoke-RestMethod "http://127.0.0.1:$ApiPort/api/health" -TimeoutSec 1; if($h.status -eq 'ok'){$healthy=$true;break}}catch{}; if($backendProcess.HasExited){break}}
  if(!$healthy){throw 'Backend did not start. Inspect .run\server-error.log.'}
}
$webReady=$false
try {$webReady=(Invoke-WebRequest "http://127.0.0.1:$WebPort" -UseBasicParsing -TimeoutSec 2).Content -match '<title>清眼'}catch{}
if(!$webReady){
  if(Get-NetTCPConnection -LocalPort $WebPort -State Listen -ErrorAction SilentlyContinue){throw "Port $WebPort is occupied by another service. Choose -WebPort with a free port."}
  $webProcess=Start-Process -FilePath $pythonPath -ArgumentList @('-m','http.server',"$WebPort",'--bind','127.0.0.1') -WorkingDirectory $webRoot -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $runRoot 'web.log') -RedirectStandardError (Join-Path $runRoot 'web-error.log')
  $webProcess.Id | Set-Content (Join-Path $runRoot 'web.pid')
  for($i=0;$i -lt 20;$i++){Start-Sleep -Milliseconds 250;try {$webReady=(Invoke-WebRequest "http://127.0.0.1:$WebPort" -UseBasicParsing -TimeoutSec 1).StatusCode -eq 200;if($webReady){break}}catch{}}
  if(!$webReady){throw 'Web server did not start. Inspect .run\web-error.log.'}
}
Write-Host "Qingyan: http://127.0.0.1:$WebPort" -ForegroundColor Green
Write-Host "API docs: http://127.0.0.1:$ApiPort/docs"
if($ApiPort -ne 8765){Write-Host "Set the app connection to http://127.0.0.1:$ApiPort (Android emulator: http://10.0.2.2:$ApiPort)."}
Write-Host 'Demo account: student / Demo@2026'
if(!$NoBrowser){Start-Process "http://127.0.0.1:$WebPort"}
