. "$PSScriptRoot/watch.ps1"
foreach ($how in 'taskbar','shown-first') {
  foreach ($what in 'dialog','dialog-alone','guest') {
    Write-Host "=== $what, window $how"
    $p = Start-Process -FilePath (node -p "require('electron')") -ArgumentList "scratch/small.cjs","--how=$how","--what=$what" -PassThru -NoNewWindow
    Start-Sleep -Seconds 9
    [Watch]::Now('electron') | ForEach-Object { Write-Host $_.Text }
    $p | Stop-Process -Force; Get-Process electron -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1
  }
}
