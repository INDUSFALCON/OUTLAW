<#
.SYNOPSIS
Exports Project Outlaw to the supported Windows Desktop build (and/or the legacy Web build) using the presets in export_presets.cfg.

.DESCRIPTION
Supported release output (default, -Target windows):
  * Windows Desktop exports/windows/ProjectOutlaw.exe

Legacy outputs (-Target web or -Target all; unmaintained since the native-PC-only direction change):
  * Web             exports/browser/index.html

Debug outputs (-Mode debug) go to exports/debug/windows and exports/debug/browser.
All of exports/ is git-ignored build output.

Requires Godot 4.8-stable with its export templates installed (matching version).
The script fails with a non-zero exit code if Godot reports an error or a required output file is missing.

.PARAMETER Godot
Godot executable to use. Defaults to $env:GODOT_BIN, then the pinned local install, then `godot` on PATH.

.PARAMETER Mode
release (default) or debug. Debug exports keep readable script stack traces.

.PARAMETER Target
windows (default) for the supported native PC target; web or all for legacy web combinations.

.PARAMETER Clean
Delete existing files (except .gitkeep) in each target output folder before exporting.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Mode debug

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File tools/export_builds.ps1 -Target web   # legacy, unmaintained
#>
[CmdletBinding()]
param(
    [string]$Godot = $env:GODOT_BIN,
    [ValidateSet('release', 'debug')]
    [string]$Mode = 'release',
    [ValidateSet('windows', 'web', 'all')]
    [string]$Target = 'windows',
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$exportsRoot = Join-Path $repoRoot 'exports'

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
Write-Host "Mode:  $Mode"

$variantDir = if ($Mode -eq 'debug') { Join-Path $exportsRoot 'debug' } else { $exportsRoot }
$jobs = @()
if ($Target -eq 'all' -or $Target -eq 'web') {
    $outDir = Join-Path $variantDir 'browser'
    $jobs += @{
        Preset = 'Web'
        Output = Join-Path $outDir 'index.html'
        OutDir = $outDir
        Required = @('index.html', 'index.js', 'index.wasm', 'index.pck')
    }
}
if ($Target -eq 'all' -or $Target -eq 'windows') {
    $outDir = Join-Path $variantDir 'windows'
    $jobs += @{
        Preset = 'Windows Desktop'
        Output = Join-Path $outDir 'ProjectOutlaw.exe'
        OutDir = $outDir
        Required = @('ProjectOutlaw.exe')
    }
}

$results = @()
foreach ($job in $jobs) {
    Write-Host ''
    Write-Host ("=== Exporting '{0}' ({1}) -> {2} ===" -f $job.Preset, $Mode, $job.Output)
    New-Item -ItemType Directory -Force -Path $job.OutDir | Out-Null
    if ($Clean) {
        Get-ChildItem -LiteralPath $job.OutDir -Force |
            Where-Object { $_.Name -ne '.gitkeep' } |
            ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force }
    }

    # Output folders must exist before Godot runs; the script creates them above.
    $godotArgs = @('--headless', '--path', $repoRoot, "--export-$Mode", $job.Preset, $job.Output)
    & $godotExe @godotArgs
    $exitCode = $LASTEXITCODE

    $missing = @()
    foreach ($name in $job.Required) {
        $path = Join-Path $job.OutDir $name
        if (-not (Test-Path -LiteralPath $path) -or (Get-Item -LiteralPath $path).Length -eq 0) {
            $missing += $name
        }
    }

    $ok = ($exitCode -eq 0) -and ($missing.Count -eq 0)
    if ($ok) {
        Write-Host ("OK  {0} exported to {1}" -f $job.Preset, $job.OutDir) -ForegroundColor Green
    } else {
        Write-Host ("FAIL  {0}: godot exit code {1}" -f $job.Preset, $exitCode) -ForegroundColor Red
        if ($missing.Count -gt 0) {
            Write-Host ("      missing or empty outputs: {0}" -f ($missing -join ', ')) -ForegroundColor Red
        }
    }

    $files = @(Get-ChildItem -LiteralPath $job.OutDir -File -Force | Where-Object { $_.Name -ne '.gitkeep' })
    $totalBytes = ($files | Measure-Object -Property Length -Sum).Sum
    foreach ($file in $files) {
        Write-Host ("      {0,12:N0} bytes  {1}" -f $file.Length, $file.Name)
    }
    Write-Host ("      total: {0:N1} MB" -f ($totalBytes / 1MB))

    $results += [pscustomobject]@{ Preset = $job.Preset; Ok = $ok; Directory = $job.OutDir }
}

$failed = 0
Write-Host ''
Write-Host '=== Export summary ==='
foreach ($result in $results) {
    if ($result.Ok) {
        Write-Host ("PASS  {0} -> {1}" -f $result.Preset, $result.Directory) -ForegroundColor Green
    } else {
        Write-Host ("FAIL  {0} -> {1}" -f $result.Preset, $result.Directory) -ForegroundColor Red
        $failed++
    }
}

if ($failed -gt 0) { exit 1 }
exit 0
