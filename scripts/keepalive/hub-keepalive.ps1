# Keeps HUB on without anyone at the PC. Task Scheduler runs this at sign-in and
# every 5 minutes; it takes a few seconds and then ends, so it costs nothing
# in between.
#
# HUB not running      -> started.
# HUB running but dead -> started again after three checks in a row (10 minutes)
#                         without an answer. HUB answers in milliseconds, also
#                         while it works hard, so a short hiccup never counts.
# Installs and maintenance are left alone: a fresh maintenance lock or a running
# installer means "wait".
param(
  [string]$Data = (Join-Path $env:USERPROFILE '.dsh'),
  [string]$App = (Join-Path $env:LOCALAPPDATA 'HUB'),
  [string]$ProcessName = 'HUB',
  [int]$AnswerSeconds = 10,
  [int]$SettleSeconds = 20,
  [int]$StartupMinutes = 6,
  # Says what it would do and changes nothing.
  [switch]$Check
)
$ErrorActionPreference = 'SilentlyContinue'
$folder = Join-Path $Data 'hub-keepalive'
$log = Join-Path $folder 'keepalive.log'
$missedFile = Join-Path $folder 'missed.txt'
$lock = Join-Path $Data 'hub-maintenance.lock'
$launcher = Join-Path $App "$ProcessName.exe"

function Write-Log($text) {
  if ($Check) { Write-Output $text; return }
  Add-Content -LiteralPath $log -Value ("{0:yyyy-MM-dd HH:mm:ss} {1}" -f (Get-Date), $text)
  if ((Get-Item -LiteralPath $log).Length -gt 512KB) {
    $tail = Get-Content -LiteralPath $log -Tail 400
    Set-Content -LiteralPath $log -Value $tail
  }
}

# Only the HUB that belongs to this folder: never another program of that name.
function Get-Hub {
  @(Get-Process -Name $ProcessName | Where-Object { $_.Path -and $_.Path.StartsWith("$App\", [StringComparison]::OrdinalIgnoreCase) })
}

function Test-Busy {
  if ((Test-Path -LiteralPath $lock) -and ((Get-Date) - (Get-Item -LiteralPath $lock).LastWriteTime).TotalMinutes -lt 30) { return $true }
  @(Get-CimInstance Win32_Process | Where-Object {
    ($_.Name -eq 'Update.exe' -and $_.ExecutablePath -like "$App\*") -or $_.Name -like "$ProcessName-*Setup*.exe"
  }).Count -gt 0
}

# Every part of HUB that listens must say something, even if only "not allowed".
# No password is needed for that and nothing is read.
function Test-Answers($hub) {
  # HUB checks itself every minute. After five failures in a row it asks for a
  # fresh start here; an old request no longer counts.
  $stuck = Join-Path $Data 'hub-health\stuck'
  if ((Test-Path -LiteralPath $stuck) -and ((Get-Date) - (Get-Item -LiteralPath $stuck).LastWriteTime).TotalMinutes -lt 3) { return $false }
  $ids = @($hub | ForEach-Object { $_.Id })
  $ports = @(Get-NetTCPConnection -State Listen | Where-Object { $ids -contains $_.OwningProcess -and $_.LocalAddress -in '127.0.0.1', '0.0.0.0', '::', '::1' })
  if ($ports.Count -eq 0) { return $false }
  foreach ($part in ($ports | Group-Object OwningProcess)) {
    $alive = $false
    foreach ($port in $part.Group) {
      $code = & "$env:SystemRoot\System32\curl.exe" -s -o NUL -m $AnswerSeconds --noproxy '*' -w '%{http_code}' "http://127.0.0.1:$($port.LocalPort)/"
      if ([int]$code -ge 100) { $alive = $true; break }
    }
    if (-not $alive) { return $false }
  }
  $true
}

function Start-Hub {
  if (!(Test-Path -LiteralPath $launcher)) { Write-Log "HUB launcher missing at $launcher"; return }
  Start-Process -FilePath $launcher -WorkingDirectory $App
}

$hub = Get-Hub
if ($hub.Count -eq 0) {
  if (Test-Busy) { Write-Log 'HUB is not running, but maintenance or an install is in progress; waiting.'; exit 0 }
  # Look twice, a few seconds apart, so a normal restart is not doubled.
  Start-Sleep -Seconds $SettleSeconds
  if ((Get-Hub).Count -gt 0) { exit 0 }
  if ($Check) { Write-Output 'would start HUB'; exit 0 }
  Remove-Item -LiteralPath $missedFile
  Start-Hub
  Write-Log 'HUB was not running; started it.'
  exit 0
}

# HUB needs a few minutes after a cold start of the PC.
$oldest = ($hub | Sort-Object StartTime | Select-Object -First 1).StartTime
if (((Get-Date) - $oldest).TotalMinutes -lt $StartupMinutes) { if ($Check) { Write-Output 'just started' }; exit 0 }

if (Test-Answers $hub) {
  if ($Check) { Write-Output 'answers' }
  else { Remove-Item -LiteralPath $missedFile }
  exit 0
}
if (Test-Busy) { Write-Log 'HUB does not answer, but maintenance or an install is in progress; waiting.'; exit 0 }

$missed = 1
# An old count, from before the PC slept or was off, does not add up.
if ((Test-Path -LiteralPath $missedFile) -and ((Get-Date) - (Get-Item -LiteralPath $missedFile).LastWriteTime).TotalMinutes -lt 12) {
  $missed = 1 + [int](Get-Content -LiteralPath $missedFile -TotalCount 1)
}
if ($Check) { Write-Output "does not answer (check $missed)"; exit 0 }
if ($missed -lt 3) {
  Set-Content -LiteralPath $missedFile -Value $missed
  Write-Log "HUB does not answer (check $missed of 3)."
  exit 0
}
Remove-Item -LiteralPath $missedFile
Set-Content -LiteralPath $lock -Value "keep-alive restart $(Get-Date)"
try {
  # With its helpers (tunnel, voice): left behind they would hold their ports.
  foreach ($one in $hub) { & "$env:SystemRoot\System32\taskkill.exe" /PID $one.Id /T /F 2>$null | Out-Null }
  Start-Sleep -Seconds 3
  Get-Hub | Stop-Process -Force
  Start-Hub
  Write-Log 'HUB did not answer three times in a row; started it again.'
} finally { Remove-Item -LiteralPath $lock }
