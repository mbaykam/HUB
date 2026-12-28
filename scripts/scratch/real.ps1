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
Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices; using System.Security.AccessControl; using System.Security.Principal;
public static class Low {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct S { public int cb; public string a, b, c; public int d, e, f, g, h, i, j, k; public short l, m; public IntPtr n, o, p, q; }
  [StructLayout(LayoutKind.Sequential)] struct P { public IntPtr a, b; public int c, d; }
  [StructLayout(LayoutKind.Sequential)] struct L { public IntPtr Sid; public int Attributes; }
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, uint a, out IntPtr t);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool CreateRestrictedToken(IntPtr t, uint f, int a, IntPtr b, int c, IntPtr d, int e, IntPtr g, out IntPtr r);
  [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool ConvertStringSidToSid(string s, out IntPtr sid);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool SetTokenInformation(IntPtr t, int c, ref L l, int n);
  [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessAsUser(IntPtr t, string a, StringBuilder c, IntPtr p, IntPtr q, bool i, uint f, IntPtr e, string d, ref S s, out P r);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool SetTokenInformation(IntPtr t, int c, ref IntPtr l, int n);
  static IntPtr Kept(byte[] b) { var m = Marshal.AllocHGlobal(b.Length); Marshal.Copy(b, 0, m, b.Length); return m; }
  static void Must(bool ok) { if (!ok) throw new System.ComponentModel.Win32Exception(); }
  public static void Start(string line) { IntPtr t, r; Must(OpenProcessToken(GetCurrentProcess(), 0xF01FF, out t)); Must(CreateRestrictedToken(t, 4, 0, IntPtr.Zero, 0, IntPtr.Zero, 0, IntPtr.Zero, out r));
    var l = new L { Attributes = 0x20 }; Must(ConvertStringSidToSid("S-1-16-8192", out l.Sid)); Must(SetTokenInformation(r, 25, ref l, Marshal.SizeOf(typeof(L)))); var me = WindowsIdentity.GetCurrent().User; var sid = new byte[me.BinaryLength]; me.GetBinaryForm(sid, 0); var owner = Kept(sid); Must(SetTokenInformation(r, 4, ref owner, IntPtr.Size));
    var acl = new RawAcl(2, 2); acl.InsertAce(0, new CommonAce(AceFlags.None, AceQualifier.AccessAllowed, 0x10000000, me, false, null)); acl.InsertAce(1, new CommonAce(AceFlags.None, AceQualifier.AccessAllowed, 0x10000000, new SecurityIdentifier("S-1-5-18"), false, null)); var raw = new byte[acl.BinaryLength]; acl.GetBinaryForm(raw, 0); var dacl = Kept(raw); Must(SetTokenInformation(r, 6, ref dacl, IntPtr.Size));
    var s = new S(); s.cb = Marshal.SizeOf(typeof(S)); P p; Must(CreateProcessAsUser(r, null, new StringBuilder(line), IntPtr.Zero, IntPtr.Zero, false, 0x10, IntPtr.Zero, null, ref s, out p)); }
}
'@
[Low]::Start("cmd.exe /c $w\hub.cmd")
for ($i = 0; $i -lt 450 -and -not (Test-Path "$w\ended"); $i++) {
  if (Test-Path "$w\sas.go") { Remove-Item "$w\sas.go"; Start-ScheduledTask sas }
  if (Test-Path "$w\admin.go") { Remove-Item "$w\admin.go"; Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File $w\admin.ps1" }
  Start-Sleep -Milliseconds 300
}
if (-not (Test-Path "$w\out.txt")) { Get-ChildItem $w | Select-Object -ExpandProperty Name; Get-WinEvent -LogName Application -MaxEvents 5 | Format-List Message }
$out = Get-Content "$w\out.txt" -Encoding UTF8; $out
scripts\admin-hands\install.ps1 -Remove | Out-Host
$left = (Test-Path 'C:\Program Files\HUB') -or (Get-ScheduledTask -TaskPath '\HUB\' -ErrorAction SilentlyContinue)
if ($left) { 'FAIL something is left after -Remove' } else { 'PASS -Remove leaves nothing' }
if ($left -or -not ($out -match 'ALL PASSED')) { exit 1 }
exit 0
