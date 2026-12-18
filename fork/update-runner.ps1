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

  Go environment: a scheduled task gets the user's environment from the registry, which
  carries Go settings for other projects (GOSUMDB=off, GOPATH on another disk, ...).
  With GOSUMDB=off Go refuses to switch to the toolchain that server/go.mod asks for, so the
  CLI build fails. The runner clears those variables for this process only (the registry is
  not touched) and builds with Go defaults, as the daemon and agent tasks do.
  -Mode dryrun also checks the CLI build: `go build` into a temp folder, then deletes it.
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

# Go defaults for this process and its children (see .DESCRIPTION). Registry values stay as they are.
$goVars = 'GOSUMDB', 'GONOSUMDB', 'GONOSUMCHECK', 'GOPRIVATE', 'GOINSECURE', 'GOPROXY', 'GOFLAGS',
  'GOPATH', 'GOMODCACHE', 'GOCACHE', 'GOTOOLCHAIN', 'GOENV'
foreach ($v in $goVars) {
  $val = [Environment]::GetEnvironmentVariable($v, 'Process')
  if ($null -ne $val) {
    Write-Log "GO-ENV: clearing $v (was '$val') for this run"
    [Environment]::SetEnvironmentVariable($v, $null, 'Process')
  }
}
$server = Join-Path $repo 'server'
Push-Location $server
Write-Log ('GO-ENV: ' + ((go env GOSUMDB GOPATH GOTOOLCHAIN 2>&1 | ForEach-Object { "$_" }) -join ' | '))
$goVersion = (go version 2>&1 | ForEach-Object { "$_" }) -join ' '
Pop-Location
Write-Log "GO-VERSION (server/): $goVersion"

$code = 0
if ($Mode -eq 'dryrun') {
  # Checks the launch path and the CLI build: update.ps1 is not started, the daemon is not touched.
  Write-Log 'DRYRUN: update.ps1 is not started'
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ("multica-dryrun-{0}" -f $PID)
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  Push-Location $server
  go build -o (Join-Path $tmp 'multica.exe') ./cmd/multica 2>&1 | ForEach-Object { Write-Log "$_" }
  $goExit = $LASTEXITCODE
  Pop-Location
  Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
  Write-Log "DRYRUN: CLI build exit=$goExit (into a temp folder, deleted)"
  if ($goExit -ne 0) { $code = 1 }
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
