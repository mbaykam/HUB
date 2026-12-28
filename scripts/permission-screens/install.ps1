# Shows Windows' permission prompts and lock screen in the HUB iPhone app, and
# lets the owner answer them there. Windows asks once for permission.
#
#   install.ps1            turns it on and connects the iPhone
#   install.ps1 -Remove    turns it off and deletes all of it
#
# It puts one small program in Program Files, where only administrators can
# change it, and a task without a schedule that starts it as Windows (SYSTEM).
# Run it again to connect another iPhone in place of the first.
param([switch]$Remove, [string]$User, [string]$PhoneFile)
$ErrorActionPreference = 'Stop'
if (-not $User) { $User = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
if (-not $PhoneFile) {
  $data = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }
  $PhoneFile = Join-Path $data 'hub-desktop\permission-phone.txt'
}

$me = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  $again = "-NoLogo -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -User $User -PhoneFile `"$PhoneFile`""
  if ($Remove) { $again += ' -Remove' }
  try { $run = Start-Process powershell.exe -ArgumentList $again -Verb RunAs -Wait -PassThru }
  catch { Write-Output 'Windows permission was not given. Nothing was changed.'; exit 1 }
  exit $run.ExitCode
}

$folder = Join-Path $env:ProgramFiles 'HUB\Permission screens'
$exe = Join-Path $folder 'hub-permission.exe'
$private = Join-Path $folder 'private'
$name = 'HUB permission screens'
function Stop-Running { Get-Process -Name 'hub-permission' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force; Start-Sleep -Milliseconds 500 }
function Remove-All {
  Unregister-ScheduledTask -TaskPath '\HUB\' -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
  Stop-Running
  if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
  $above = Split-Path $folder
  if ((Test-Path -LiteralPath $above) -and -not (Get-ChildItem -LiteralPath $above -Force)) { Remove-Item -LiteralPath $above }
}
try {
  if ($Remove) { Remove-All; Write-Output 'Permission screens on the iPhone are off, and the program is deleted.'; exit 0 }
  Stop-Running
  New-Item -ItemType Directory -Force $folder | Out-Null
  # The keys: only Windows itself and administrators may read them.
  $rights = New-Object Security.AccessControl.DirectorySecurity
  $rights.SetSecurityDescriptorSddlForm('O:BAG:BAD:PAI(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
  [IO.Directory]::CreateDirectory($private, $rights) | Out-Null
  [IO.Directory]::SetAccessControl($private, $rights)
  # Made where no other program can change it on the way.
  $env:TEMP = $private; $env:TMP = $private
  $made = Join-Path $folder ('hub-permission-' + $PID + '.exe')
  Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'hub-permission.cs'))) -ReferencedAssemblies System.Core, System.Drawing, System.Numerics, System.Web.Extensions -OutputType ConsoleApplication -OutputAssembly $made
  Move-Item $made $exe -Force

  & $exe setup $User $PhoneFile
  if ($LASTEXITCODE -ne 0) {
    # A phone that was connected before keeps working.
    if (-not (Test-Path (Join-Path $private 'settings.json'))) { Remove-All }
    Start-Sleep -Seconds 6; exit 1
  }

  $action = New-ScheduledTaskAction -Execute "`"$exe`"" -Argument 'run'
  $who = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
  $how = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 12) -Priority 4
  Register-ScheduledTask -TaskPath '\HUB\' -TaskName $name -Action $action -Principal $who -Settings $how -Force `
    -Description 'Shows Windows permission prompts and the lock screen to the owner in the HUB iPhone app. Runs only while they control the PC and such a screen is up.' | Out-Null
  # The owner may start it, and nothing more.
  $service = New-Object -ComObject Schedule.Service; $service.Connect()
  $service.GetFolder('\HUB').GetTask($name).SetSecurityDescriptor("O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;GRGX;;;$User)", 0)
  Write-Output 'Permission screens on the iPhone are on.'
  Start-Sleep -Seconds 3
  exit 0
} catch {
  Write-Output ('This did not work: ' + $_.Exception.Message)
  Start-Sleep -Seconds 8
  exit 2
}
