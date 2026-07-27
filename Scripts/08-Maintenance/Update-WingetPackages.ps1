<#
.SYNOPSIS
    Lists and installs available application updates using winget.

.DESCRIPTION
    Wraps the winget CLI so its text output becomes objects you can filter and report on.
    Handles the two things that make scripted winget painful: parsing its column layout,
    and skipping packages that always report an upgrade but never take one.

.PARAMETER Upgrade
    Actually install the available upgrades. Without this the script only reports.

.PARAMETER PackageId
    Restrict to these package IDs, e.g. 'Google.Chrome'.

.PARAMETER ExcludeId
    Package IDs to skip.

.PARAMETER IncludeUnknown
    Include packages whose installed version winget cannot determine. These frequently
    fail to upgrade cleanly, so they are excluded by default.

.PARAMETER AcceptAgreements
    Pass the source and package agreement acceptance flags. Required for unattended runs.

.EXAMPLE
    .\Update-WingetPackages.ps1

.EXAMPLE
    .\Update-WingetPackages.ps1 -Upgrade -AcceptAgreements -ExcludeId Microsoft.Teams

.NOTES
    Part of the PowerShell Tool Box. Requires winget (App Installer) on Windows 10 1809+.
    Run elevated for machine-scope packages.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Upgrade,
    [string[]]$PackageId,
    [string[]]$ExcludeId,
    [switch]$IncludeUnknown,
    [switch]$AcceptAgreements
)

$winget = Get-Command winget.exe -ErrorAction SilentlyContinue
if (-not $winget) {
    throw 'winget was not found. Install "App Installer" from the Microsoft Store, or use Windows 10 1809 or later.'
}

Write-Verbose "Using $($winget.Source)"
Write-Host 'Checking for available upgrades...' -ForegroundColor Cyan

$raw = & winget.exe upgrade --include-unknown 2>&1 | Out-String
$lines = $raw -split "`r?`n"

# winget draws a row of dashes under the header; the data starts after it.
$separatorIndex = ($lines | Select-String -Pattern '^-{10,}' | Select-Object -First 1).LineNumber
if (-not $separatorIndex) {
    Write-Host 'No upgrades available, or winget output could not be parsed.' -ForegroundColor Green
    return
}

$headerLine = $lines[$separatorIndex - 2]

# Column positions come from the header, since the columns are space-padded.
$idStart      = $headerLine.IndexOf('Id')
$versionStart = $headerLine.IndexOf('Version')
$availStart   = $headerLine.IndexOf('Available')
$sourceStart  = $headerLine.IndexOf('Source')

if ($idStart -lt 0 -or $versionStart -lt 0 -or $availStart -lt 0) {
    throw 'Could not parse the winget output header. The winget version may have changed its layout.'
}

$packages = [System.Collections.Generic.List[object]]::new()

foreach ($line in ($lines | Select-Object -Skip $separatorIndex)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    if ($line -match '^\d+ upgrades? available' -or $line -match 'package\(s\) have') { continue }
    if ($line.Length -lt $availStart) { continue }

    $name      = $line.Substring(0, $idStart).Trim()
    $id        = $line.Substring($idStart, $versionStart - $idStart).Trim()
    $installed = $line.Substring($versionStart, $availStart - $versionStart).Trim()
    $available = if ($sourceStart -gt 0 -and $line.Length -gt $sourceStart) {
        $line.Substring($availStart, $sourceStart - $availStart).Trim()
    } else {
        $line.Substring($availStart).Trim()
    }
    $source = if ($sourceStart -gt 0 -and $line.Length -gt $sourceStart) { $line.Substring($sourceStart).Trim() } else { $null }

    if (-not $id) { continue }

    $packages.Add([pscustomobject]@{
        Name             = $name
        Id               = $id
        InstalledVersion = $installed
        AvailableVersion = $available
        Source           = $source
        Result           = 'Not attempted'
    })
}

# --- Filter --------------------------------------------------------------------
$targets = $packages
if ($PackageId)        { $targets = $targets | Where-Object { $PackageId -contains $_.Id } }
if ($ExcludeId)        { $targets = $targets | Where-Object { $ExcludeId -notcontains $_.Id } }
if (-not $IncludeUnknown) {
    $targets = $targets | Where-Object { $_.InstalledVersion -notmatch '^Unknown' }
}

Write-Host "$(@($packages).Count) upgrade(s) available, $(@($targets).Count) selected." -ForegroundColor Cyan

if (-not $Upgrade) {
    return $packages
}

# --- Upgrade -------------------------------------------------------------------
foreach ($package in $targets) {
    if (-not $PSCmdlet.ShouldProcess($package.Id, "Upgrade $($package.InstalledVersion) -> $($package.AvailableVersion)")) {
        $package.Result = 'WhatIf'
        continue
    }

    Write-Host "Upgrading $($package.Name) ($($package.Id))..." -ForegroundColor Yellow

    $wingetArgs = @('upgrade', '--id', $package.Id, '--exact', '--silent')
    if ($AcceptAgreements) {
        $wingetArgs += @('--accept-source-agreements', '--accept-package-agreements')
    }

    try {
        $output = & winget.exe @wingetArgs 2>&1 | Out-String
        $package.Result = if ($LASTEXITCODE -eq 0) { 'Upgraded' }
                          elseif ($output -match 'No applicable upgrade') { 'No applicable upgrade found' }
                          elseif ($output -match 'cancelled|Cancelled') { 'Cancelled' }
                          else { "Failed (exit $LASTEXITCODE)" }

        Write-Verbose $output
    }
    catch {
        $package.Result = "Failed: $($_.Exception.Message)"
    }
}

$packages

$upgraded = @($packages | Where-Object Result -eq 'Upgraded').Count
Write-Host "`n$upgraded package(s) upgraded successfully." -ForegroundColor Green
