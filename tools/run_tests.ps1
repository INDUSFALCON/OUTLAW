<#
.SYNOPSIS
Runs the automated checks for Project Outlaw and returns a non-zero exit code on failure.

.DESCRIPTION
Groups:
  * Unit tests             headless GDScript suites (tests/test_runner.gd)
  * Integration smoke test headless run of the real main scene + player (tests/integration/smoke_flow.tscn)
  * Network integration    four headless peers (host + 2 clients + a rejected joiner) run the real main scene
                           over ENet (tools/run_network_test.ps1)
  * Visual capture         windowed screenshots + performance sample (opt-in with -WithVisualCapture)

Each group runs in its own process(es) so a crash in one cannot hide the other results.

.PARAMETER Godot
Godot executable to use. Defaults to $env:GODOT_BIN, then the pinned local install, then `godot` on PATH.

.PARAMETER SkipUnit
Do not run the headless unit tests.

.PARAMETER SkipIntegration
Do not run the headless integration smoke test.

.PARAMETER SkipNetwork
Do not run the four-peer headless network integration test.

.PARAMETER WithVisualCapture
Also run the windowed visual capture. Needs a desktop session; it briefly opens a game window and writes to artifacts/screenshots/.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools/run_tests.ps1 -WithVisualCapture
#>
[CmdletBinding()]
param(
    [string]$Godot = $env:GODOT_BIN,
    [switch]$SkipUnit,
    [switch]$SkipIntegration,
    [switch]$SkipNetwork,
    [switch]$WithVisualCapture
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
Write-Host "Godot: $godotExe"

$steps = @()
if (-not $SkipUnit) {
    $steps += @{
        Name = 'Unit tests (headless)'
        Args = @('--headless', '--path', $repoRoot, '--script', 'res://tests/test_runner.gd')
    }
}
if (-not $SkipIntegration) {
    $steps += @{
        Name = 'Integration smoke test (headless)'
        Args = @('--headless', '--fixed-fps', '60', '--path', $repoRoot, 'res://tests/integration/smoke_flow.tscn')
    }
}
if (-not $SkipNetwork) {
    $steps += @{
        Name = 'Network integration test (4 peers, headless)'
        Script = (Join-Path $PSScriptRoot 'run_network_test.ps1')
    }
}
if ($WithVisualCapture) {
    $steps += @{
        Name = 'Visual capture + performance sample (windowed)'
        Args = @('--path', $repoRoot, '--disable-vsync', 'res://tests/visual/capture_screens.tscn')
    }
}

if ($steps.Count -eq 0) {
    Write-Host 'Nothing to run: every test group was skipped.'
    exit 0
}

$results = @()
foreach ($step in $steps) {
    Write-Host ''
    Write-Host ("=== {0} ===" -f $step.Name)
    if ($step.ContainsKey('Script')) {
        & $step.Script -Godot $godotExe
        $stepExit = $LASTEXITCODE
    } else {
        $godotArgs = $step.Args
        & $godotExe @godotArgs
        $stepExit = $LASTEXITCODE
    }
    $results += [pscustomobject]@{ Step = $step.Name; ExitCode = $stepExit }
}

$failed = 0
Write-Host ''
Write-Host '=== Test summary ==='
foreach ($result in $results) {
    if ($result.ExitCode -eq 0) {
        Write-Host ("PASS  {0}" -f $result.Step) -ForegroundColor Green
    } else {
        Write-Host ("FAIL  {0} (exit code {1})" -f $result.Step, $result.ExitCode) -ForegroundColor Red
        $failed++
    }
}

if ($failed -gt 0) { exit 1 }
exit 0
