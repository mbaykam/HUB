. "$PSScriptRoot/watch.ps1"
$exe = (Get-ChildItem out -Recurse -Filter HUB.exe | Select-Object -First 1).FullName
Write-Host "exe $exe"
$state = Join-Path $env:USERPROFILE '.minke\desktop\window-state.json'
$cdp = '--remote-debugging-port=9333'
function Ask($x) { node "$PSScriptRoot/cdp.mjs" $x }
function Loaded { [bool](@(Ask 'document.readyState + document.body.childElementCount' 2>$null) -match '^http://.*complete') }
function Close-Hub { $w = Main HUB; [Watch]::PostMessage($w.H, 0x10, 0, 0) | Out-Null; $gone = Until 40 { -not (Get-Process HUB -ErrorAction SilentlyContinue) }; Check $gone 'HUB closes'; if(-not $gone){ Get-Process HUB | Stop-Process -Force; Start-Sleep 2 }; if (Test-Path $state) { Write-Host ('state ' + (Get-Content $state -Raw)) } }
function Shown($label) { Write-Host "--- windows during: $label"; [Watch]::Stop() | ForEach-Object { Write-Host $_ } }
function Launch { Start-Process -FilePath $exe -ArgumentList $cdp }

Write-Host '=== 1 first start'
[Watch]::Start('HUB'); Launch
Check (Until 120 { Loaded }) 'the HUB page loads behind the minimized window'
Start-Sleep 5
$w = Main HUB; Check ($w -and $w.Iconic) 'the window is in the taskbar'
Check (-not [Watch]::EverOpen) 'the window never flashed up'
Shown 'first start'
Write-Host (Ask 'document.visibilityState + " " + innerWidth + "x" + innerHeight')

Write-Host '=== 2 open from the taskbar'
$clock=[Diagnostics.Stopwatch]::StartNew(); [Watch]::ShowWindow($w.H, 9) | Out-Null; Write-Host "restore call $($clock.ElapsedMilliseconds) ms"
Start-Sleep 3; $w = Main HUB; Write-Host $w.Text; Check (-not $w.Iconic) 'it opens from the taskbar'
Write-Host (Ask 'document.visibilityState + " " + innerWidth + "x" + innerHeight + " " + document.body.innerText.slice(0,300)')
foreach ($i in 1..3) { $clock.Restart(); [Watch]::ShowWindow($w.H, 6) | Out-Null; $a=$clock.ElapsedMilliseconds; Start-Sleep 1; $clock.Restart(); [Watch]::ShowWindow($w.H, 9) | Out-Null; Write-Host "minimize $a ms, restore $($clock.ElapsedMilliseconds) ms"; Start-Sleep 1 }

Write-Host '=== 3 leave it maximized, minimize, restart twice'
[Watch]::ShowWindow($w.H, 3) | Out-Null; Start-Sleep 1; [Watch]::ShowWindow($w.H, 6) | Out-Null; Start-Sleep 1; Close-Hub
Check ((Get-Content $state | ConvertFrom-Json).isMaximized) 'maximized is remembered when closed from the taskbar'
foreach ($n in 1..2) {
  [Watch]::Start('HUB'); Launch; Check (Until 120 { Loaded }) "restart $n loads"; Start-Sleep 3
  $w = Main HUB; Check ($w -and $w.Iconic) "restart $n is in the taskbar"; Check (-not [Watch]::EverOpen) "restart $n never flashed up"
  Shown "restart $n"
  if ($n -eq 1) { Close-Hub; Check ((Get-Content $state | ConvertFrom-Json).isMaximized) 'still remembered after a restart nobody opened' }
}

Write-Host '=== 4 opening HUB again'
Launch; Start-Sleep 5; $w = Main HUB; Write-Host $w.Text
Check ((-not $w.Iconic) -and $w.Zoomed) 'a second launch opens it, maximized as it was left'
Check (@([Watch]::Now('HUB') | Where-Object Main).Count -eq 1) 'one window'
Close-Hub

Write-Host '=== 5 opening HUB while it is still starting'
foreach ($ms in 300,900,1500,2500) {
  [Watch]::Start('HUB'); Launch; Start-Sleep -Milliseconds $ms; Launch
  Check (Until 120 { Loaded }) "loads (second launch after $ms ms)"; Start-Sleep 3
  $w = Main HUB; Check ($w -and -not $w.Iconic) "a second launch after $ms ms leaves the window open"
  Shown "second launch after $ms ms"; Close-Hub
}

Write-Host '=== 6 an error while HUB is in the taskbar'
Launch; Check (Until 120 { Loaded }) 'loads'; Start-Sleep 5
$main = (Get-Process HUB | Sort-Object StartTime | Select-Object -First 1).Id
$ids = (Get-Process HUB).Id
$child = Get-NetTCPConnection -State Listen | Where-Object { $ids -contains $_.OwningProcess -and $_.OwningProcess -ne $main } | Select-Object -First 1
Stop-Process -Id $child.OwningProcess -Force; Start-Sleep 6
$all = [Watch]::Now('HUB'); $all | ForEach-Object { Write-Host $_.Text }
Check (@($all | Where-Object { -not $_.Iconic -and -not $_.Main }).Count -gt 0) 'the error box is on screen'
Get-Process HUB -ErrorAction SilentlyContinue | Stop-Process -Force
if ($script:failed) { throw "$script:failed checks failed" }
