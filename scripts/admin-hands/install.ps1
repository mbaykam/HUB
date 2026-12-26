# Lets the owner click inside administrator windows (Task Manager, installers,
# Registry Editor) from the iPhone. Windows asks once for permission.
#
#   install.ps1            turns it on
#   install.ps1 -Remove    turns it off and deletes it
#
# It puts one small program in Program Files, where only administrators can
# change it, and a task that HUB may start. The task has no schedule.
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
try {
  Get-Process -Name 'hub-hands' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force
  if ($Remove) {
    Unregister-ScheduledTask -TaskPath '\HUB\' -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
    if (Test-Path $exe) { Start-Sleep -Milliseconds 500; Remove-Item $exe -Force }
    if ((Test-Path $folder) -and -not (Get-ChildItem $folder -Force)) { Remove-Item $folder }
    Write-Output 'Clicking in administrator windows is off.'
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
  Write-Output 'Clicking in administrator windows is on.'
  exit 0
} catch {
  Write-Output ('Nothing usable was installed: ' + $_.Exception.Message)
  Start-Sleep -Seconds 8
  exit 2
}
