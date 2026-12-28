# Makes PC control from the iPhone work everywhere: clicks inside administrator
# windows (Task Manager, installers, Registry Editor), and Windows' own screens
# (permission prompts, the lock screen, Ctrl+Alt+Del), which are otherwise black.
# Windows asks once for permission.
#
#   install.ps1            turns it on
#   install.ps1 -Remove    turns it off and deletes it
#
# It puts two small programs in Program Files, where only administrators can
# change them, and a task for each that HUB may start. Neither has a schedule.
# hub-hands runs as the owner with administrator rights. hub-permission runs as
# Windows itself (SYSTEM), because nothing else can open Windows' own screens.
param([switch]$Remove, [string]$User, [string]$HubFolder)
$ErrorActionPreference = 'Stop'
if (-not $User) { $User = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
if (-not $HubFolder) { $HubFolder = Join-Path $env:LOCALAPPDATA 'HUB' }

$me = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  $again = "-NoLogo -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -User $User -HubFolder `"$HubFolder`""
  if ($Remove) { $again += ' -Remove' }
  try { $run = Start-Process powershell.exe -ArgumentList $again -Verb RunAs -Wait -PassThru }
  catch { Write-Output 'Windows permission was not given. Nothing was changed.'; exit 1 }
  exit $run.ExitCode
}

$folder = Join-Path $env:ProgramFiles 'HUB'
$exe = Join-Path $folder 'hub-hands.exe'
$name = 'HUB administrator clicks'
$screensExe = Join-Path $folder 'hub-permission.exe'
$screensName = 'HUB permission screens'
try {
  Get-Process -Name 'hub-hands', 'hub-permission' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe -or $_.Path -eq $screensExe } | Stop-Process -Force
  Start-Sleep -Milliseconds 500
  if ($Remove) {
    foreach ($task in $name, $screensName) { Unregister-ScheduledTask -TaskPath '\HUB\' -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue }
    foreach ($file in $exe, $screensExe) { if (Test-Path $file) { Remove-Item $file -Force } }
    if ((Test-Path $folder) -and -not (Get-ChildItem $folder -Force)) { Remove-Item $folder }
    Write-Output 'Administrator windows and Windows'' own screens are off for the iPhone.'
    exit 0
  }
  New-Item -ItemType Directory -Force $folder | Out-Null
  $made = Join-Path $folder ('hub-hands-' + $PID + '.exe')
  Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'hub-hands.cs'))) -ReferencedAssemblies System.Core, System.Web.Extensions -OutputType WindowsApplication -OutputAssembly $made
  Move-Item $made $exe -Force
  $action = New-ScheduledTaskAction -Execute "`"$exe`"" -Argument ("hub-hands `"" + (Join-Path $HubFolder 'app-') + "`"")
  $who = New-ScheduledTaskPrincipal -UserId $User -LogonType Interactive -RunLevel Highest
  $how = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 12)
  Register-ScheduledTask -TaskPath '\HUB\' -TaskName $name -Action $action -Principal $who -Settings $how -Force `
    -Description 'Lets the owner click in administrator windows from the HUB iPhone app. Runs only while they control the PC.' | Out-Null

  $made = Join-Path $folder ('hub-permission-' + $PID + '.exe')
  Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'hub-permission.cs'))) -ReferencedAssemblies System.Core, System.Drawing, System.Web.Extensions -OutputType WindowsApplication -OutputAssembly $made
  Move-Item $made $screensExe -Force
  $action = New-ScheduledTaskAction -Execute "`"$screensExe`"" -Argument ("run hub-permission $User `"" + (Join-Path $HubFolder 'app-') + "`"")
  $who = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
  Register-ScheduledTask -TaskPath '\HUB\' -TaskName $screensName -Action $action -Principal $who -Settings $how -Force `
    -Description 'Shows Windows permission prompts and the lock screen in the HUB iPhone app. Runs only while such a screen is up and the owner watches the PC.' | Out-Null
  # A task of Windows itself can only be started by administrators unless it says otherwise.
  $service = New-Object -ComObject Schedule.Service; $service.Connect()
  $service.GetFolder('\HUB').GetTask($screensName).SetSecurityDescriptor("O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$User)", 0)
  Write-Output 'Administrator windows and Windows'' own screens are on for the iPhone.'
  exit 0
} catch {
  Write-Output ('Nothing usable was installed: ' + $_.Exception.Message)
  Start-Sleep -Seconds 8
  exit 2
}
