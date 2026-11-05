$ErrorActionPreference='Stop'
$projectRoot=[IO.Path]::GetFullPath((Split-Path $PSScriptRoot -Parent))
$expectedPython=Join-Path $projectRoot '.venv\Scripts\python.exe'
foreach($serviceName in @('server','web')){
  $pidFile=Join-Path $projectRoot ".run\$serviceName.pid"
  if(!(Test-Path -LiteralPath $pidFile)){continue}
  $servicePid=[int](Get-Content -LiteralPath $pidFile -Raw)
  $serviceProcess=Get-CimInstance Win32_Process -Filter "ProcessId=$servicePid" -ErrorAction SilentlyContinue
  if($serviceProcess -and $serviceProcess.ExecutablePath -eq $expectedPython -and $serviceProcess.CommandLine -match '(uvicorn|http.server)'){
    # A Windows virtualenv launcher starts a child interpreter; stop only its verified children.
    $children=Get-CimInstance Win32_Process -Filter "ParentProcessId=$servicePid" -ErrorAction SilentlyContinue
    foreach($child in $children){
      if($child.Name -eq 'python.exe' -and $child.CommandLine -match '(uvicorn main:app|http.server 5180)'){
        Stop-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
      }
    }
    Stop-Process -Id $servicePid -ErrorAction SilentlyContinue
    Write-Host "Stopped $serviceName."
  }elseif($serviceProcess){Write-Warning "PID $servicePid is no longer this project's service; left untouched."}
  Remove-Item -LiteralPath $pidFile -Force
}
