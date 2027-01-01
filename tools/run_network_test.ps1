<#
.SYNOPSIS
Runs the four-peer LAN co-op network integration test for Project Outlaw and returns a non-zero exit code on failure.

.DESCRIPTION
Launches four headless Godot processes that run the real application scene
(res://tests/network/net_peer.tscn, one role per process) and coordinate
through flag files in artifacts/network_test/flags:

  host     ALPHA hosts a 3-player LAN session on -Port (peer 1, slot 0)
  reject   ECHO checks menu validation, an unreachable port and the full-session rejection
  bravo    BRAVO joins as slot 1, moves, drives the parked car, fights, is damaged, dies, respawns and is disconnected when the host quits
  charlie  CHARLIE joins as slot 2, observes BRAVO, is refused the occupied car, then quits to menu

Each peer writes its own stdout/stderr log to artifacts/network_test/logs. A peer
writes the shared "abort" flag when it records a failure so the others fail fast.
The script prints a PASS/FAIL line per peer plus the last log lines of any
failed peer. Exit code 0 means every peer exited 0 with zero failed checks.

.PARAMETER Godot
Godot executable to use. Defaults to $env:GODOT_BIN, then the pinned local install, then `godot` on PATH.

.PARAMETER Port
Host listen port. The unreachable-port probe uses Port + 1.

.PARAMETER TimeoutSeconds
How long to wait for all peers to exit after the last join. Defaults to 120.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_network_test.ps1
#>
[CmdletBinding()]
param(
    [string]$Godot = $env:GODOT_BIN,
    [int]$Port = 27015,
    [int]$TimeoutSeconds = 120
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

function Resolve-Godot([string]$Candidate) {
    if ($Candidate) {
        if (Test-Path -LiteralPath $Candidate) { return (Resolve-Path -LiteralPath $Candidate).Path }
        $cmd = Get-Command $Candidate -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        throw "Godot executable not found: $Candidate (pass -Godot <path> or set GODOT_BIN)."
    }
    $pinned = 'G:\Tools\Godot\4.8-stable\Godot_v4.8-stable_win64_console.exe'
    if (Test-Path -LiteralPath $pinned) { return $pinned }
    $cmd = Get-Command 'godot' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw 'Godot executable not found. Pass -Godot <path> or set GODOT_BIN.'
}

$godotExe = Resolve-Godot $Godot
$deadPort = $Port + 1
$artifactRoot = Join-Path $repoRoot 'artifacts\network_test'
$flagDir = Join-Path $artifactRoot 'flags'
$logDir = Join-Path $artifactRoot 'logs'
foreach ($dir in @($flagDir, $logDir)) {
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
}
$flagArg = ($flagDir -replace '\\', '/')

$script:peers = @{}
$script:order = @()

function Test-Flag {
    param([string]$Name)
    return (Test-Path -LiteralPath (Join-Path $flagDir $Name))
}

# Waits for a cross-peer flag. Returns false on timeout or when any peer aborts.
function Wait-Flag {
    param([string]$Name, [double]$TimeoutSec)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (Test-Flag $Name) { return $true }
        if (Test-Flag 'abort') { return $false }
        Start-Sleep -Milliseconds 40
    }
    return (Test-Flag $Name)
}

function Start-Peer {
    param([string]$Role, [string]$PeerName, [int]$GamePort, [int]$ProbePort)
    $outLog = Join-Path $logDir ("{0}.out.log" -f $Role)
    $errLog = Join-Path $logDir ("{0}.err.log" -f $Role)
    # Start-Process joins ArgumentList with spaces without quoting, so args that
    # may contain spaces (the project path and the flag directory) are quoted here.
    $argList = @(
        '--headless',
        '--path', ('"{0}"' -f $repoRoot),
        'res://tests/network/net_peer.tscn',
        '--',
        ("--role={0}" -f $Role),
        ("--name={0}" -f $PeerName),
        ("--port={0}" -f $GamePort),
        ("--deadport={0}" -f $ProbePort),
        '--address=127.0.0.1',
        ("--flagdir=`"{0}`"" -f $flagArg)
    )
    $proc = Start-Process -FilePath $godotExe -ArgumentList $argList -PassThru -WindowStyle Hidden -WorkingDirectory $repoRoot -RedirectStandardOutput $outLog -RedirectStandardError $errLog
    $null = $proc.Handle
    $script:peers[$Role] = [pscustomobject]@{
        Role = $Role
        Process = $proc
        OutLog = $outLog
        ErrLog = $errLog
        TimedOut = $false
    }
    $script:order += $Role
    Write-Host ("  launched {0} ({1}, pid {2})" -f $Role, $PeerName, $proc.Id)
}

function Stop-Peer {
    param($Peer)
    if ($null -eq $Peer -or $null -eq $Peer.Process) { return }
    try {
        if (-not $Peer.Process.HasExited) {
            $previous = $ErrorActionPreference
            $ErrorActionPreference = 'SilentlyContinue'
            & taskkill.exe /PID $Peer.Process.Id /T /F *> $null
            $ErrorActionPreference = $previous
        }
    } catch {
    }
}

Write-Host ("Godot: {0}" -f $godotExe)
Write-Host ("Flags: {0}" -f $flagArg)
Write-Host ("Ports: host {0}, unreachable probe {1}" -f $Port, $deadPort)
Write-Host ''
Write-Host '=== Network integration test (4 headless peers) ==='

$failureReason = ''
try {
    Start-Peer -Role 'host' -PeerName 'ALPHA' -GamePort $Port -ProbePort $deadPort
    if (-not (Wait-Flag -Name 'host_ready' -TimeoutSec 25)) {
        $failureReason = 'host did not become ready (host_ready)'
    }
    if (-not $failureReason) {
        Start-Peer -Role 'reject' -PeerName 'ECHO' -GamePort $Port -ProbePort $deadPort
        Start-Peer -Role 'bravo' -PeerName 'BRAVO' -GamePort $Port -ProbePort $deadPort
        if (-not (Wait-Flag -Name 'bravo_joined' -TimeoutSec 25)) {
            $failureReason = 'BRAVO did not join (bravo_joined)'
        }
    }
    if (-not $failureReason) {
        Start-Peer -Role 'charlie' -PeerName 'CHARLIE' -GamePort $Port -ProbePort $deadPort
        if (-not (Wait-Flag -Name 'charlie_joined' -TimeoutSec 25)) {
            $failureReason = 'CHARLIE did not join (charlie_joined)'
        }
    }
    if (-not $failureReason) {
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while ($true) {
            $running = @($script:peers.Values | Where-Object { -not $_.Process.HasExited })
            if ($running.Count -eq 0) { break }
            if ((Get-Date) -ge $deadline) {
                foreach ($peer in $running) { $peer.TimedOut = $true }
                $names = ($running | ForEach-Object { $_.Role }) -join ', '
                $failureReason = ("peers still running after {0} s: {1}" -f $TimeoutSeconds, $names)
                break
            }
            Start-Sleep -Milliseconds 50
        }
    }
} finally {
    foreach ($role in $script:order) {
        Stop-Peer $script:peers[$role]
    }
}

Start-Sleep -Milliseconds 150

$totalChecks = 0
$totalFailures = 0
$failedPeers = 0
$reports = @()
foreach ($role in $script:order) {
    $peer = $script:peers[$role]
    $peer.Process.Refresh()
    $exitCode = $null
    if ($peer.Process.HasExited) { $exitCode = $peer.Process.ExitCode }
    $resultLine = ''
    $checks = 0
    $failures = 0
    if (Test-Path -LiteralPath $peer.OutLog) {
        $lines = @(Get-Content -LiteralPath $peer.OutLog -ErrorAction SilentlyContinue)
        $found = $lines | Select-String -Pattern '^NET_TEST RESULT role=(\S+) checks=(\d+) failures=(\d+)' | Select-Object -Last 1
        if ($found) {
            $resultLine = $found.Line
            $checks = [int]$found.Matches[0].Groups[2].Value
            $failures = [int]$found.Matches[0].Groups[3].Value
        }
    }
    $ok = (-not $peer.TimedOut) -and ($null -ne $exitCode) -and ($exitCode -eq 0) -and ($failures -eq 0) -and ($checks -gt 0) -and ($resultLine -ne '')
    $totalChecks += $checks
    $totalFailures += $failures
    if (-not $ok) { $failedPeers++ }
    $reports += [pscustomobject]@{
        Role = $role
        Ok = $ok
        ExitCode = $exitCode
        Checks = $checks
        Failures = $failures
        TimedOut = $peer.TimedOut
        OutLog = $peer.OutLog
        ErrLog = $peer.ErrLog
    }
}

Write-Host ''
Write-Host '=== Network test summary ==='
foreach ($report in $reports) {
    if ($report.Ok) {
        Write-Host ("PASS  {0,-8} exit={1} checks={2} failures={3}" -f $report.Role, $report.ExitCode, $report.Checks, $report.Failures) -ForegroundColor Green
    } else {
        $exitText = 'killed'
        if ($null -ne $report.ExitCode) { $exitText = [string]$report.ExitCode }
        Write-Host ("FAIL  {0,-8} exit={1} checks={2} failures={3} timedOut={4}" -f $report.Role, $exitText, $report.Checks, $report.Failures, $report.TimedOut) -ForegroundColor Red
    }
}
if ($failureReason) {
    Write-Host ("ORCHESTRATOR FAILURE: {0}" -f $failureReason) -ForegroundColor Red
}
Write-Host ("TOTAL peers={0} checks={1} failures={2}" -f $reports.Count, $totalChecks, $totalFailures)

if ($failureReason -or $failedPeers -gt 0 -or $reports.Count -eq 0) {
    Write-Host ''
    Write-Host '=== Failure details ==='
    foreach ($report in $reports) {
        if ($report.Ok) { continue }
        Write-Host ("--- {0}: stdout tail ({1}) ---" -f $report.Role, $report.OutLog)
        if (Test-Path -LiteralPath $report.OutLog) {
            Get-Content -LiteralPath $report.OutLog -Tail 30 | ForEach-Object { Write-Host ("  {0}" -f $_) }
        } else {
            Write-Host '  (no stdout log)'
        }
        Write-Host ("--- {0}: stderr tail ({1}) ---" -f $report.Role, $report.ErrLog)
        if (Test-Path -LiteralPath $report.ErrLog) {
            Get-Content -LiteralPath $report.ErrLog -Tail 15 | ForEach-Object { Write-Host ("  {0}" -f $_) }
        } else {
            Write-Host '  (no stderr log)'
        }
    }
    $flags = @(Get-ChildItem -LiteralPath $flagDir -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    Write-Host ("Flags present: {0}" -f ($flags -join ', '))
    exit 1
}
exit 0
