<#
.SYNOPSIS
  Starts fork/update.ps1 outside the Multica daemon, through Windows Task Scheduler. Read FORK.md first.
.DESCRIPTION
  An agent task runs inside the daemon's Job Object (KILL_ON_JOB_CLOSE), so anything it starts
  directly dies when update.ps1 stops the daemon. This script registers a one-shot scheduled
  task (\Multica\MulticaForkUpdate) for the current user; the Task Scheduler service starts
  fork/update-runner.ps1, which runs update.ps1 and writes fork/logs/<time>-<mode>.log.

  -Mode rebuild|update   start update.ps1 in that mode (after -DelaySeconds)
  -Mode dryrun           check the launch path only: no build, the daemon is not touched
  -Status                show the scheduled task state and the tail of the latest log

  Refuses to start while another run is in progress, or while agent tasks other than the
  caller's own are running (override with -Force).
#>
param(
  [ValidateSet('update', 'rebuild', 'dryrun')] [string]$Mode,
  [switch]$Status,
  [int]$DelaySeconds = 30,
  [switch]$Force,
  [int]$Tail = 40
)

$ErrorActionPreference = 'Stop'
$taskPath = '\Multica\'
$taskName = 'MulticaForkUpdate'
$logDir = Join-Path $PSScriptRoot 'logs'
$runner = Join-Path $PSScriptRoot 'update-runner.ps1'
$cli = if ($env:MULTICA_CLI_PATH) { $env:MULTICA_CLI_PATH } else { 'C:\Tools\multica\multica.exe' }

function Get-LatestLog {
  if (-not (Test-Path $logDir)) { return $null }
  Get-ChildItem -LiteralPath $logDir -Filter '*.log' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

$task = Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction SilentlyContinue

if ($Status) {
  if ($task) {
    $info = $task | Get-ScheduledTaskInfo
    Write-Host "Task:            $taskPath$taskName"
    Write-Host "State:           $($task.State)"
    Write-Host "LastRunTime:     $($info.LastRunTime)"
    Write-Host "LastTaskResult:  $($info.LastTaskResult)  (0 = ok, 267009 = still running)"
  } else { Write-Host 'Scheduled task not registered yet.' }
  $latest = Get-LatestLog
  if ($latest) {
    Write-Host "Log:             $($latest.FullName)"
    Write-Host '----'
    Get-Content -LiteralPath $latest.FullName -Tail $Tail -Encoding utf8
  } else { Write-Host 'No logs yet.' }
  exit 0
}

if (-not $Mode) { Write-Host 'Specify -Mode rebuild|update|dryrun or -Status.'; exit 2 }

if ($task -and $task.State -eq 'Running') {
  Write-Host "[STOP] A run is already in progress. Check it with: fork/update-detached.ps1 -Status"
  exit 1
}

if ($Mode -ne 'dryrun') {
  # A rebuild stops the daemon and kills every running agent task.
  $allowed = if ($env:MULTICA_AGENT_ID) { 1 } else { 0 }
  try {
    $st = (& $cli daemon status --output json 2>$null | Out-String) | ConvertFrom-Json
    $active = @($st.active_tasks)
  } catch { $active = @() }
  if ($active.Count -gt $allowed -and -not $Force) {
    Write-Host "[STOP] $($active.Count) agent task(s) running; a rebuild would kill them:"
    $active | ForEach-Object { Write-Host "    $($_.issue_identifier)  $($_.agent_name)  $($_.phase)" }
    Write-Host 'Wait for them to finish, or pass -Force.'
    exit 1
  }
}

New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log = Join-Path $logDir ('{0:yyyyMMdd-HHmmss}-{1}.log' -f (Get-Date), $Mode)
$pwsh = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
if (-not (Test-Path $pwsh)) { $pwsh = (Get-Command pwsh -ErrorAction Stop).Source }

$arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$runner`" -Mode $Mode -Log `"$log`" -DelaySeconds $DelaySeconds"
$action = New-ScheduledTaskAction -Execute $pwsh -Argument $arguments -WorkingDirectory (Split-Path -Parent $PSScriptRoot)
$principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 2) -MultipleInstances IgnoreNew `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskPath $taskPath -TaskName $taskName -Action $action -Principal $principal -Settings $settings `
  -Description 'Multica fork: fork/update.ps1 outside the daemon (see FORK.md). Started by fork/update-detached.ps1.' -Force | Out-Null
Start-ScheduledTask -TaskPath $taskPath -TaskName $taskName

# Confirm the scheduler really started the runner before this process can be killed.
for ($i = 0; $i -lt 20 -and -not (Test-Path $log); $i++) { Start-Sleep -Milliseconds 500 }
if (-not (Test-Path $log)) { Write-Host "[STOP] The scheduled task did not write $log within 10 s. Check Task Scheduler: $taskPath$taskName"; exit 1 }
Write-Host "[OK] Started $taskPath$taskName, mode=$Mode, update.ps1 starts in $DelaySeconds s."
Write-Host "Log: $log"
Get-Content -LiteralPath $log -Encoding utf8 | Out-Host
Write-Host 'Check later with: fork/update-detached.ps1 -Status'
exit 0
