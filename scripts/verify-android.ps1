param([string]$Device='emulator-5554', [switch]$NativeShare)
$ErrorActionPreference='Stop'
$projectRoot=Split-Path $PSScriptRoot -Parent
$health=Invoke-RestMethod 'http://127.0.0.1:8765/api/health' -TimeoutSec 3
if($health.mode -ne 'demo' -or $health.image_configured -or $health.voice_configured){
  throw 'This test requires the local demo backend without image/voice providers.'
}
$adbCommand=Get-Command adb -ErrorAction SilentlyContinue
$adbPath=if($adbCommand){$adbCommand.Source}elseif($env:ANDROID_HOME){Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe'}elseif($env:ANDROID_SDK_ROOT){Join-Path $env:ANDROID_SDK_ROOT 'platform-tools\adb.exe'}else{
  $localProperties=Join-Path $projectRoot 'app\android\local.properties'
  $sdkLine=if(Test-Path -LiteralPath $localProperties){Get-Content -LiteralPath $localProperties | Where-Object {$_ -match '^sdk.dir='} | Select-Object -First 1}
  if(!$sdkLine){throw 'Add adb to PATH or set ANDROID_HOME.'}
  $sdkRoot=($sdkLine -replace '^sdk.dir=','').Replace('\:',':').Replace('\\','\')
  Join-Path $sdkRoot 'platform-tools\adb.exe'
}
if(!(Test-Path -LiteralPath $adbPath)){throw 'Android adb executable was not found.'}
$screenRoot=Join-Path $projectRoot 'docs\screenshots'
New-Item -ItemType Directory -Path $screenRoot -Force | Out-Null
$shareCaptured=$false
Push-Location (Join-Path $projectRoot 'app')
try {
  $testArgs=@('test','integration_test/android_flow_test.dart','-d',$Device,'--dart-define=API_BASE_URL=http://10.0.2.2:8765')
  if($NativeShare){$testArgs+='--dart-define=VERIFY_NATIVE_SHARE=true'}
  & flutter @testArgs | ForEach-Object {
    Write-Host $_
    if($_ -match 'QINGYAN_(DRAFTS|RESTORED|REVIEW)_READY'){
      $captureName=switch($Matches[1]){'DRAFTS'{'android-drafts'} 'RESTORED'{'android-restored'} 'REVIEW'{'android-record-review'}}
      & $adbPath -s $Device shell screencap -p "/sdcard/$captureName.png"
      & $adbPath -s $Device pull "/sdcard/$captureName.png" (Join-Path $screenRoot "$captureName.png") | Out-Null
    }
    if($NativeShare -and $_ -match 'QINGYAN_MODEL_SETTINGS_READY'){
      & $adbPath -s $Device shell screencap -p /sdcard/qingyan-model-settings.png
      & $adbPath -s $Device pull /sdcard/qingyan-model-settings.png (Join-Path $screenRoot 'android-model-settings.png') | Out-Null
    }
    if($NativeShare -and $_ -match 'QINGYAN_NATIVE_SHARE_READY'){
      $activity=& $adbPath -s $Device shell dumpsys activity activities
      if(($activity -join "`n") -notmatch '(ChooserActivity|IntentResolver)'){
        throw 'Expected Android share sheet was not visible; no device input was sent.'
      }
      # Wait for the native transition before capturing the share sheet.
      Start-Sleep -Milliseconds 1500
      & $adbPath -s $Device shell uiautomator dump /sdcard/qingyan-export.xml | Out-Null
      & $adbPath -s $Device pull /sdcard/qingyan-export.xml (Join-Path $screenRoot 'android-export-share.xml') | Out-Null
      & $adbPath -s $Device shell screencap -p /sdcard/qingyan-export.png
      & $adbPath -s $Device pull /sdcard/qingyan-export.png (Join-Path $screenRoot 'android-export-share.png')
      # Dismiss only. Never select a receiving app, contact or share destination.
      & $adbPath -s $Device shell input keyevent KEYCODE_BACK
      $shareCaptured=$true
    }
  }
  if($LASTEXITCODE){throw 'Android integration test failed.'}
  if($NativeShare -and !$shareCaptured){throw 'Native share capture was not reached.'}
} finally {Pop-Location}
Write-Host 'Android verification passed. Test accounts contain synthetic data only.' -ForegroundColor Green
