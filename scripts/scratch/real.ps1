param($part)
$ErrorActionPreference = 'Stop'
$k = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
# As on a normal Windows 11 PC
Set-ItemProperty $k DisableCAD 1; Set-ItemProperty $k ConsentPromptBehaviorAdmin 5; Set-ItemProperty $k ConsentPromptBehaviorUser 3; Set-ItemProperty $k PromptOnSecureDesktop 1
if ($part -eq 'cad') { Set-ItemProperty $k SoftwareSASGeneration 3 -Type DWord }
$w = 'C:\probe'; New-Item -ItemType Directory $w | Out-Null; icacls $w /grant '*S-1-1-0:(OI)(CI)F' | Out-Null
$secret = 'Aa1!probe-Zz9'
New-LocalUser plain3 -Password (ConvertTo-SecureString $secret -AsPlainText -Force) | Out-Null; Add-LocalGroupMember Users plain3
if ($part -in 'lock', 'password') { net user $env:USERNAME $secret | Out-Null }
New-Item -ItemType Directory "$w\HUB\app-1" | Out-Null; Copy-Item (Get-Command node).Source "$w\HUB\app-1\HUB.exe"
@'
param($mark)
$Host.UI.RawUI.WindowTitle = "ask-$mark"
for ($i = 0; $i -lt 150 -and -not (Test-Path "C:\probe\$mark.go"); $i++) { Start-Sleep -Milliseconds 200 }
Start-Sleep -Milliseconds 300
try { Start-Process cmd.exe -ArgumentList "/c echo yes > C:\probe\$mark.yes" -Verb RunAs } catch { $_.Exception.Message | Out-File "C:\probe\$mark.no" }
'@ | Set-Content "$w\ask.ps1"
@'
param($who, $mark)
Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File C:\probe\ask.ps1 $mark" -Credential (New-Object pscredential "$env:COMPUTERNAME\$who", (ConvertTo-SecureString 'Aa1!probe-Zz9' -AsPlainText -Force)) -WorkingDirectory C:\probe
'@ | Set-Content "$w\as.ps1"
if ($part -eq 'prompt') { New-LocalUser owner2 -Password (ConvertTo-SecureString $secret -AsPlainText -Force) | Out-Null; Add-LocalGroupMember Administrators owner2; Add-LocalGroupMember Users owner2 }
# The first sign-in of a new user is slow
if ($part -in 'prompt', 'password') { Start-Process cmd.exe -ArgumentList '/c exit' -Wait -WorkingDirectory C:\probe -Credential (New-Object pscredential "$env:COMPUTERNAME\$(if ($part -eq 'prompt') { 'owner2' } else { 'plain3' })", (ConvertTo-SecureString $secret -AsPlainText -Force)) }
@'
Add-Type -AssemblyName System.Windows.Forms
$f = New-Object Windows.Forms.Form; $f.Text = 'admin window'; $f.StartPosition = 'Manual'; $f.Location = '100,100'; $f.Size = '500,300'; $f.TopMost = $true
$t = New-Object Windows.Forms.TextBox; $t.Multiline = $true; $t.Location = '10,10'; $t.Size = '460,100'; $t.add_TextChanged({ [IO.File]::WriteAllText('C:\probe\typed.txt', $t.Text) })
$b = New-Object Windows.Forms.Button; $b.Text = 'Press'; $b.Location = '10,150'; $b.Size = '200,60'; $b.add_Click({ [IO.File]::WriteAllText('C:\probe\pressed.txt', 'yes') })
$f.Controls.AddRange(@($b, $t)); $f.add_Shown({ $f.Activate(); [IO.File]::WriteAllText('C:\probe\admin.up', '1') }); $f.ShowDialog()
'@ | Set-Content "$w\admin.ps1"
'Add-Type -Name S -Namespace N -MemberDefinition ''[DllImport("sas.dll")] public static extern void SendSAS(bool asUser);''; [N.S]::SendSAS($false)' | Set-Content "$w\sas.ps1"
Register-ScheduledTask -TaskName sas -Action (New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -ExecutionPolicy Bypass -File $w\sas.ps1") -Principal (New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount) | Out-Null
Copy-Item scripts\scratch\art.ps1 $w

scripts\admin-hands\install.ps1 -HubFolder "$w\HUB" | Out-Host
if ($LASTEXITCODE) { exit 1 }
# HUB runs as a normal program of the same user, not as administrator
$go = "/c cd /d $PWD && C:\probe\HUB\app-1\HUB.exe --experimental-transform-types --import ./scripts/register-path-aliases.mts scripts/scratch/real.mjs $part > C:\probe\out.txt 2>&1 & echo ended > C:\probe\ended"
Set-Content "$w\hub.cmd" ('@' + $go.Substring(3)) -Encoding ascii
runas /trustlevel:0x20000 "cmd /c $w\hub.cmd"
for ($i = 0; $i -lt 480 -and -not (Test-Path "$w\ended"); $i++) {
  if (Test-Path "$w\sas.go") { Remove-Item "$w\sas.go"; Start-ScheduledTask sas }
  if (Test-Path "$w\admin.go") { Remove-Item "$w\admin.go"; Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File $w\admin.ps1" }
  Start-Sleep -Milliseconds 300
}
$out = Get-Content "$w\out.txt" -Encoding UTF8; $out
scripts\admin-hands\install.ps1 -Remove | Out-Host
$left = (Test-Path 'C:\Program Files\HUB') -or (Get-ScheduledTask -TaskPath '\HUB\' -ErrorAction SilentlyContinue)
if ($left) { 'FAIL something is left after -Remove' } else { 'PASS -Remove leaves nothing' }
if ($left -or -not ($out -match 'ALL PASSED')) { exit 1 }
exit 0
