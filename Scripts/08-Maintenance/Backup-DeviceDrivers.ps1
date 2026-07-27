<#
.SYNOPSIS
    Exports third-party device drivers so they can be reinstalled after a rebuild.

.DESCRIPTION
    Before reimaging a machine with awkward hardware, export its drivers. This wraps DISM's
    driver export, produces a manifest of what was captured, and can generate a restore
    script to reinstall them on the rebuilt machine.

.PARAMETER Path
    Folder to export drivers to. Created if it does not exist.

.PARAMETER CreateRestoreScript
    Also write a Restore-Drivers.ps1 into the export folder.

.PARAMETER IncludeManifest
    Write a CSV manifest of the exported drivers. Default on.

.EXAMPLE
    .\Backup-DeviceDrivers.ps1 -Path D:\DriverBackup\LAPTOP01

.EXAMPLE
    .\Backup-DeviceDrivers.ps1 -Path \\nas\drivers\$env:COMPUTERNAME -CreateRestoreScript

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. Only third-party (OEM) drivers are
    exported; Windows in-box drivers come with the OS and do not need backing up.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Path,
    [switch]$CreateRestoreScript,
    [bool]$IncludeManifest = $true
)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'This script must be run from an elevated PowerShell session.'
}

if (-not (Test-Path -LiteralPath $Path)) {
    if ($PSCmdlet.ShouldProcess($Path, 'Create export folder')) {
        New-Item -Path $Path -ItemType Directory -Force | Out-Null
    }
}

# --- Inventory before exporting ------------------------------------------------
Write-Host 'Enumerating third-party drivers...' -ForegroundColor Cyan

$drivers = try {
    Get-WindowsDriver -Online -ErrorAction Stop | Where-Object { -not $_.Inbox }
}
catch {
    Write-Warning "Get-WindowsDriver failed, falling back to pnputil: $($_.Exception.Message)"
    @()
}

if (-not $drivers) {
    # pnputil fallback for hosts where the DISM cmdlets are unavailable.
    $pnpOutput = & pnputil.exe /enum-drivers 2>&1 | Out-String
    $drivers = foreach ($block in ($pnpOutput -split "`r?`n`r?`n")) {
        if ($block -match 'Published Name:\s*(\S+)') {
            [pscustomobject]@{
                Driver       = $Matches[1]
                ProviderName = if ($block -match 'Original Name:\s*(.+)') { $Matches[1].Trim() } else { $null }
                ClassName    = if ($block -match 'Class Name:\s*(.+)')    { $Matches[1].Trim() } else { $null }
                Version      = if ($block -match 'Driver Version:\s*(.+)'){ $Matches[1].Trim() } else { $null }
                Date         = $null
                Inbox        = $false
            }
        }
    }
}

Write-Host "$(@($drivers).Count) third-party driver package(s) found." -ForegroundColor Cyan

# --- Export --------------------------------------------------------------------
if (-not $PSCmdlet.ShouldProcess($Path, "Export $(@($drivers).Count) driver package(s)")) {
    return $drivers
}

Write-Host 'Exporting drivers (this can take several minutes)...' -ForegroundColor Yellow
$exportOutput = & dism.exe /Online /Export-Driver /Destination:"$Path" 2>&1 | Out-String
$exportSucceeded = ($LASTEXITCODE -eq 0)

if (-not $exportSucceeded) {
    Write-Warning "DISM export returned exit code $LASTEXITCODE."
    Write-Verbose $exportOutput
}

$exportedFolders = Get-ChildItem -LiteralPath $Path -Directory -ErrorAction SilentlyContinue
$exportedSize = (Get-ChildItem -LiteralPath $Path -Recurse -File -ErrorAction SilentlyContinue |
    Measure-Object -Property Length -Sum).Sum

# --- Manifest ------------------------------------------------------------------
$manifest = foreach ($driver in $drivers) {
    [pscustomobject]@{
        PublishedName = $driver.Driver
        Provider      = $driver.ProviderName
        Class         = $driver.ClassName
        Version       = $driver.Version
        Date          = $driver.Date
        OriginalFile  = $driver.OriginalFileName
    }
}

if ($IncludeManifest) {
    $manifestPath = Join-Path $Path 'driver-manifest.csv'
    $manifest | Export-Csv -Path $manifestPath -NoTypeInformation
    Write-Host "Manifest: $manifestPath" -ForegroundColor Cyan

    # A small readme so whoever finds this folder in six months knows what it is.
    @"
Driver backup
=============
Source computer : $env:COMPUTERNAME
Model           : $((Get-CimInstance Win32_ComputerSystem).Model)
Serial          : $((Get-CimInstance Win32_BIOS).SerialNumber)
OS              : $((Get-CimInstance Win32_OperatingSystem).Caption)
Exported        : $(Get-Date -Format 'yyyy-MM-dd HH:mm')
Packages        : $(@($exportedFolders).Count)
Size            : $([math]::Round($exportedSize / 1MB, 2)) MB

To restore on a rebuilt machine, run from an elevated prompt:
    pnputil /add-driver "<this folder>\*.inf" /subdirs /install
"@ | Set-Content -LiteralPath (Join-Path $Path 'README.txt') -Encoding utf8
}

# --- Restore script ------------------------------------------------------------
if ($CreateRestoreScript) {
    $restoreScript = @'
<#
.SYNOPSIS
    Reinstalls the drivers exported alongside this script.
.NOTES
    Generated by Backup-DeviceDrivers.ps1 (PowerShell Tool Box). Run elevated.
#>
[CmdletBinding(SupportsShouldProcess)]
param()

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this from an elevated PowerShell session.' }

$driverPath = $PSScriptRoot
Write-Host "Installing drivers from: $driverPath" -ForegroundColor Cyan

if ($PSCmdlet.ShouldProcess($driverPath, 'Install all INF drivers')) {
    & pnputil.exe /add-driver "$driverPath\*.inf" /subdirs /install
    if ($LASTEXITCODE -eq 0) { Write-Host 'Drivers installed. Reboot to finish.' -ForegroundColor Green }
    else { Write-Warning "pnputil returned exit code $LASTEXITCODE." }
}
'@
    $restorePath = Join-Path $Path 'Restore-Drivers.ps1'
    $restoreScript | Set-Content -LiteralPath $restorePath -Encoding utf8
    Write-Host "Restore script: $restorePath" -ForegroundColor Cyan
}

[pscustomobject]@{
    ComputerName    = $env:COMPUTERNAME
    ExportPath      = $Path
    DriversFound    = @($drivers).Count
    PackagesExported= @($exportedFolders).Count
    SizeMB          = [math]::Round($exportedSize / 1MB, 2)
    Success         = $exportSucceeded
    ManifestWritten = $IncludeManifest
    RestoreScript   = $CreateRestoreScript
    ExportedOn      = Get-Date
}
