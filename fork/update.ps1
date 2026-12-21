<#
.SYNOPSIS
  Fork maintenance for SourceSurfer/multica. Read FORK.md first.
.DESCRIPTION
  -Mode update   Merge upstream/main into main (no rebase, no push), then rebuild.
  -Mode rebuild  Rebuild server/web images and the CLI from the current checkout and restart.
  Runs on Windows PowerShell 5.1 and PowerShell 7. Docker runs inside a WSL distro.
#>
param(
  [ValidateSet('update', 'rebuild')] [string]$Mode = 'rebuild',
  [string]$CliDir = 'C:\Tools\multica',
  [string]$Distro = 'Ubuntu',
  [string]$KeepAliveScript = 'C:\Tools\docker\wsl-docker-keepalive.vbs'
)

$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $PSScriptRoot
Set-Location $repo

function Step([string]$t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Ok([string]$t) { Write-Host "[OK] $t" -ForegroundColor Green }
function Warn([string]$t) { Write-Host "[!] $t" -ForegroundColor Yellow }
function Fail([string]$t) { Write-Host "[STOP] $t" -ForegroundColor Red; exit 1 }

function Read-DotEnv([string]$file) {
  $map = @{}
  foreach ($line in Get-Content -LiteralPath $file) {
    if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { $map[$Matches[1]] = $Matches[2].Trim() }
  }
  return $map
}

function Test-DistroRunning {
  $running = (wsl.exe -l --running -q) -replace "`0", '' | ForEach-Object { $_.Trim() }
  return ($running -contains $Distro)
}

# ---------- 1. Merge upstream (update mode only) ----------
$merged = $false
if ($Mode -eq 'update') {
  Step 'Checking the working tree'
  $branch = (git rev-parse --abbrev-ref HEAD).Trim()
  if ($branch -ne 'main') { Fail "Current branch is '$branch', expected 'main'." }
  if (Test-Path (Join-Path $repo '.git\MERGE_HEAD')) {
    Fail 'A merge is already in progress. Finish it (resolve, git commit) and run -Mode rebuild, or abort it with: git merge --abort'
  }
  $dirty = git status --porcelain
  if ($dirty) { Fail ("Uncommitted changes, commit them first:`n" + ($dirty -join "`n")) }

  Step 'Fetching upstream'
  git fetch upstream 2>&1 | ForEach-Object { "$_" } | Out-Host
  if ($LASTEXITCODE -ne 0) { Fail 'git fetch upstream failed.' }
  $behind = [int](git rev-list --count main..upstream/main)
  if ($behind -eq 0) {
    Ok 'Already up to date with upstream/main. Nothing to rebuild.'
    exit 0
  }
  Write-Host "$behind new upstream commit(s):"
  git log --oneline main..upstream/main | Select-Object -First 30 | Out-Host
  $before = (git rev-parse --short HEAD).Trim()
  git merge --no-edit upstream/main 2>&1 | ForEach-Object { "$_" } | Out-Host
  if ($LASTEXITCODE -ne 0) {
    $conflicts = git diff --name-only --diff-filter=U
    Fail ("Merge conflict in:`n" + ($conflicts -join "`n") + "`nResolve it keeping everything listed in FORK.md, git commit, then run: fork/update.ps1 -Mode rebuild. To give up: git merge --abort")
  }
  Ok "Merged upstream/main: $before -> $((git rev-parse --short HEAD).Trim())"
  $merged = $true
}

# ---------- 2. .env rules from FORK.md ----------
Step 'Checking .env against FORK.md'
$envFile = Join-Path $repo '.env'
if (-not (Test-Path $envFile)) { Fail '.env is missing. It is not in git; restore it from a backup before rebuilding.' }
$dotenv = Read-DotEnv $envFile
$example = Read-DotEnv (Join-Path $repo '.env.example')
$missing = $example.Keys | Where-Object { -not $dotenv.ContainsKey($_) } | Sort-Object
if ($missing) {
  Warn 'Keys from .env.example that are not in .env (review; add on purpose, keep telemetry and external services off):'
  $missing | ForEach-Object { Write-Host "    $_" }
} else { Ok 'No new keys in .env.example.' }
$required = [ordered]@{ APP_ENV = 'development'; MULTICA_DEV_VERIFICATION_CODE = '888888'; DO_NOT_TRACK = 'true'; ANALYTICS_DISABLED = 'true'; FRONTEND_PORT = '3010' }
$bad = @()
foreach ($k in $required.Keys) { if ($dotenv[$k] -ne $required[$k]) { $bad += "$k must be '$($required[$k])' (now '$($dotenv[$k])')" } }
foreach ($k in 'JWT_SECRET', 'MULTICA_VCS_SECRET_KEY', 'POSTGRES_PASSWORD') { if (-not $dotenv[$k]) { $bad += "$k is empty" } }
if ($bad) { Fail (".env does not match FORK.md:`n" + ($bad -join "`n")) }
Ok '.env matches FORK.md.'

# ---------- 3. Server and web images ----------
Step "Starting Docker in WSL ($Distro)"
if (-not (Test-DistroRunning)) {
  if (Test-Path $KeepAliveScript) { Start-Process wscript.exe -ArgumentList "`"$KeepAliveScript`"" }
  Start-Sleep -Seconds 3
}
wsl.exe -d $Distro -u root -e systemctl start docker 2>&1 | ForEach-Object { "$_" } | Out-Host
if ($LASTEXITCODE -ne 0) { Fail 'Could not start Docker in WSL.' }

$commit = (git rev-parse --short HEAD).Trim()
$wslRepo = '/mnt/' + $repo.Substring(0, 1).ToLower() + ($repo.Substring(2) -replace '\\', '/')
Step 'Building server and web from this checkout and restarting them (takes several minutes)'
wsl.exe -d $Distro -u root -e sh -c "cd '$wslRepo' && VERSION=fork-$commit COMMIT=$commit make selfhost-build" 2>&1 | ForEach-Object { "$_" } | Out-Host
if ($LASTEXITCODE -ne 0) { Fail 'Image build or start failed (see output above).' }

# ---------- 4. CLI ----------
Step "Building the CLI into $CliDir"
$cli = Join-Path $CliDir 'multica.exe'
$newCli = Join-Path $CliDir 'multica.new.exe'
New-Item -ItemType Directory -Force -Path $CliDir | Out-Null
$full = (git rev-parse HEAD).Trim()
$date = Get-Date -Format o
Push-Location (Join-Path $repo 'server')
go build -ldflags "-X main.version=fork-$commit -X main.commit=$commit -X main.buildCommit=$full -X main.date=$date" -o $newCli ./cmd/multica 2>&1 | ForEach-Object { "$_" } | Out-Host
$goExit = $LASTEXITCODE
Pop-Location
if ($goExit -ne 0) { Fail 'CLI build failed; the installed CLI and daemon were left untouched.' }
$daemonPid = $null
if (Test-Path $cli) {
  try { $daemonPid = ((& $cli daemon status --output json 2>$null | Out-String) | ConvertFrom-Json).pid } catch { }
  & $cli daemon stop 2>&1 | ForEach-Object { "$_" } | Out-Host
  # `daemon stop` returns before the daemon process exits, and multica.exe stays locked until it does.
  # Wait for that exact PID; never kill it.
  if ($daemonPid) {
    for ($i = 0; $i -lt 60 -and (Get-Process -Id $daemonPid -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 500 }
    if (Get-Process -Id $daemonPid -ErrorAction SilentlyContinue) { Warn "Daemon process $daemonPid is still running after 30 s." }
    else { Ok "Daemon process $daemonPid exited." }
  }
}
$moved = $false
for ($i = 1; $i -le 10 -and -not $moved; $i++) {
  try { Move-Item -Force -LiteralPath $newCli -Destination $cli -ErrorAction Stop; $moved = $true }
  catch { Warn "Replacing the CLI failed (try $i/10): $($_.Exception.Message)"; Start-Sleep -Seconds 3 }
}
& $cli daemon start 2>&1 | ForEach-Object { "$_" } | Out-Host
if (-not $moved) { Fail "The new CLI was not installed ($newCli is left in place); the daemon was started with the old CLI." }
Ok "CLI replaced with fork-$commit."

# ---------- 5. Health ----------
Step 'Checking health'
$healthy = $false
for ($i = 0; $i -lt 30 -and -not $healthy; $i++) {
  try {
    $h = Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 http://localhost:8080/health
    if ($h.Content -match '"status":"ok"') { $healthy = $true }
  } catch { Start-Sleep -Seconds 2 }
}
if (-not $healthy) { Fail 'Backend /health did not answer ok.' }
Ok 'Backend /health ok.'
$status = ((& $cli daemon status 2>&1 | ForEach-Object { "$_" }) -join "`n")
Write-Host $status
if ($status -notmatch 'Daemon:\s+running') { Fail 'Daemon is not running.' }
if ($status -notmatch "Version:\s+fork-$commit\b") { Fail "The daemon does not run fork-$commit (see Version above)." }
Ok "Done. Running fork-$commit."
if ($merged) {
  Warn 'Go through the checklist in FORK.md, then push: git push origin main'
}
exit 0
