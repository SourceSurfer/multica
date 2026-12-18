<#
.SYNOPSIS
  Runs fork/update.ps1 inside a Windows Task Scheduler task and writes a log. Read FORK.md first.
.DESCRIPTION
  Do not run this by hand: fork/update-detached.ps1 registers a scheduled task that starts it.
  The scheduler, not the Multica daemon, is the parent process, so `daemon stop` inside
  update.ps1 cannot kill this script.

  The log gets every line of update.ps1 with a timestamp, then a footer:
    RESULT: exit=<code> mode=<mode> ...
    DAEMON-AFTER: running|not running
  If update.ps1 failed and the daemon is not running afterwards, the runner starts the
  daemon once with the installed CLI (it never kills anything) and logs the outcome.
#>
param(
  [Parameter(Mandatory)] [ValidateSet('update', 'rebuild', 'dryrun')] [string]$Mode,
  [Parameter(Mandatory)] [string]$Log,
  [int]$DelaySeconds = 0,
  [string]$CliDir = 'C:\Tools\multica'
)

$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $PSScriptRoot
$cli = Join-Path $CliDir 'multica.exe'

function Write-Log([string]$t) {
  Add-Content -LiteralPath $Log -Encoding utf8 -Value ('[{0:HH:mm:ss}] {1}' -f (Get-Date), $t)
}

function Get-DaemonStatus {
  if (-not (Test-Path $cli)) { return 'CLI not found' }
  return ((& $cli daemon status 2>&1 | ForEach-Object { "$_" }) -join "`n")
}

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Log) | Out-Null
Write-Log "START mode=$Mode pid=$PID repo=$repo"
$parent = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
$parentName = (Get-CimInstance Win32_Process -Filter "ProcessId=$parent" -ErrorAction SilentlyContinue).Name
Write-Log "parent pid=$parent name=$parentName (expected: svchost.exe = Task Scheduler)"
Write-Log ("HEAD " + (git -C $repo rev-parse HEAD 2>&1))
if ($DelaySeconds -gt 0) {
  Write-Log "waiting $DelaySeconds s so the launching agent can finish its turn"
  Start-Sleep -Seconds $DelaySeconds
}

$code = 0
if ($Mode -eq 'dryrun') {
  # Checks the launch path only: no build, no daemon stop.
  Write-Log 'DRYRUN: update.ps1 is not started'
  (Get-DaemonStatus) -split "`n" | ForEach-Object { Write-Log $_ }
} else {
  $pwsh = (Get-Process -Id $PID).Path
  $update = Join-Path $PSScriptRoot 'update.ps1'
  # With stdout redirected, Write-Host and Out-Host of the child go to stdout, so the log gets everything.
  & $pwsh -NoProfile -ExecutionPolicy Bypass -File $update -Mode $Mode 2>&1 |
    ForEach-Object { Write-Log ("$_" -replace "$([char]27)\[[0-9;]*m", '') }
  $code = $LASTEXITCODE
}

$status = Get-DaemonStatus
$running = $status -match 'Daemon:\s+running'
if (-not $running -and $Mode -ne 'dryrun' -and (Test-Path $cli)) {
  Write-Log 'RECOVERY: daemon is not running after update.ps1, starting it once with the installed CLI'
  & $cli daemon start 2>&1 | ForEach-Object { Write-Log "$_" }
  Start-Sleep -Seconds 5
  $status = Get-DaemonStatus
  $running = $status -match 'Daemon:\s+running'
  $status -split "`n" | ForEach-Object { Write-Log $_ }
}
Write-Log ("HEAD " + (git -C $repo rev-parse HEAD 2>&1))
Write-Log "RESULT: exit=$code mode=$Mode"
Write-Log ('DAEMON-AFTER: ' + $(if ($running) { 'running' } else { 'not running' }))
exit $code
