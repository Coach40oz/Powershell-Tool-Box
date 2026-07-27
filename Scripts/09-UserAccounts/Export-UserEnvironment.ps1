<#
.SYNOPSIS
    Captures a user's environment (drives, printers, settings) so it can be restored.

.DESCRIPTION
    Before a PC refresh, capture the things that are tedious to rebuild by hand: mapped
    network drives, installed printers and the default, desktop shortcuts, browser bookmark
    file locations, and Outlook profile registry entries. Produces a JSON file plus a
    restore script that reapplies what it can.

.PARAMETER Path
    Folder to write the capture to.

.PARAMETER IncludeShortcuts
    Also copy the user's desktop shortcuts. Default on.

.PARAMETER CreateRestoreScript
    Write a Restore-UserEnvironment.ps1 alongside the capture. Default on.

.EXAMPLE
    .\Export-UserEnvironment.ps1 -Path D:\Migration\jdoe

.EXAMPLE
    .\Export-UserEnvironment.ps1 -Path \\nas\migrations\$env:USERNAME -IncludeShortcuts:$false

.NOTES
    Part of the PowerShell Tool Box. Run as the user whose environment you are capturing.
    Credentials are never captured; mapped drives will need reauthentication on restore.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [bool]$IncludeShortcuts = $true,
    [bool]$CreateRestoreScript = $true
)

if (-not (Test-Path -LiteralPath $Path)) {
    New-Item -Path $Path -ItemType Directory -Force | Out-Null
}

Write-Host "Capturing the environment for $env:USERDOMAIN\$env:USERNAME..." -ForegroundColor Cyan

# --- Mapped drives -------------------------------------------------------------
$drives = Get-CimInstance -ClassName Win32_MappedLogicalDisk -ErrorAction SilentlyContinue | ForEach-Object {
    [pscustomobject]@{
        DriveLetter = $_.DeviceID
        RemotePath  = $_.ProviderName
        VolumeName  = $_.VolumeName
        Persistent  = $true
    }
}
# Include non-persistent mappings the CIM class misses.
Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue |
    Where-Object { $_.DisplayRoot -like '\\*' } |
    ForEach-Object {
        $letter = "$($_.Name):"
        if ($drives.DriveLetter -notcontains $letter) {
            $drives += [pscustomobject]@{
                DriveLetter = $letter
                RemotePath  = $_.DisplayRoot
                VolumeName  = $null
                Persistent  = $false
            }
        }
    }

Write-Host "  Mapped drives: $(@($drives).Count)" -ForegroundColor DarkGray

# --- Printers ------------------------------------------------------------------
$printers = Get-CimInstance -ClassName Win32_Printer -ErrorAction SilentlyContinue | ForEach-Object {
    [pscustomobject]@{
        Name       = $_.Name
        ShareName  = $_.ShareName
        ServerName = $_.ServerName
        PortName   = $_.PortName
        DriverName = $_.DriverName
        Network    = $_.Network
        Default    = $_.Default
        Location   = $_.Location
    }
}
Write-Host "  Printers: $(@($printers).Count)" -ForegroundColor DarkGray

# --- Environment variables (user scope) ----------------------------------------
$userVars = [Environment]::GetEnvironmentVariables('User').GetEnumerator() | ForEach-Object {
    [pscustomobject]@{ Name = $_.Key; Value = $_.Value }
}

# --- Outlook profiles (registry paths only, no credentials) --------------------
$outlookProfiles = @()
foreach ($version in '16.0', '15.0', '14.0') {
    $profileKey = "HKCU:\SOFTWARE\Microsoft\Office\$version\Outlook\Profiles"
    if (Test-Path -Path $profileKey) {
        $outlookProfiles += Get-ChildItem -Path $profileKey -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{ OfficeVersion = $version; ProfileName = $_.PSChildName; RegistryPath = $_.PSPath }
        }
    }
}

# --- Browser data locations ----------------------------------------------------
$browsers = @(
    @{ Name = 'Edge';    Path = "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default" }
    @{ Name = 'Chrome';  Path = "$env:LOCALAPPDATA\Google\Chrome\User Data\Default" }
    @{ Name = 'Firefox'; Path = "$env:APPDATA\Mozilla\Firefox\Profiles" }
) | Where-Object { Test-Path -LiteralPath $_.Path } | ForEach-Object {
    [pscustomobject]@{
        Browser      = $_.Name
        ProfilePath  = $_.Path
        BookmarkFile = if ($_.Name -in 'Edge', 'Chrome') { Join-Path $_.Path 'Bookmarks' } else { $null }
        SizeMB       = [math]::Round((Get-ChildItem -LiteralPath $_.Path -Recurse -File -ErrorAction SilentlyContinue |
                        Measure-Object -Property Length -Sum).Sum / 1MB, 2)
    }
}

# --- Shortcuts -----------------------------------------------------------------
$shortcutCount = 0
if ($IncludeShortcuts) {
    $shortcutDir = Join-Path $Path 'DesktopShortcuts'
    New-Item -Path $shortcutDir -ItemType Directory -Force | Out-Null

    foreach ($desktop in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory'))) {
        if (-not $desktop -or -not (Test-Path -LiteralPath $desktop)) { continue }
        Get-ChildItem -LiteralPath $desktop -Filter '*.lnk' -ErrorAction SilentlyContinue | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $shortcutDir -Force -ErrorAction SilentlyContinue
            $shortcutCount++
        }
    }
    Write-Host "  Desktop shortcuts: $shortcutCount" -ForegroundColor DarkGray
}

# --- Write the capture ---------------------------------------------------------
$capture = [pscustomobject]@{
    CapturedOn      = (Get-Date).ToString('o')
    UserName        = $env:USERNAME
    Domain          = $env:USERDOMAIN
    ComputerName    = $env:COMPUTERNAME
    OperatingSystem = (Get-CimInstance Win32_OperatingSystem).Caption
    MappedDrives    = @($drives)
    Printers        = @($printers)
    EnvironmentVars = @($userVars)
    OutlookProfiles = @($outlookProfiles)
    Browsers        = @($browsers)
    ShortcutCount   = $shortcutCount
}

$capturePath = Join-Path $Path 'user-environment.json'
$capture | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $capturePath -Encoding utf8
Write-Host "Capture written to: $capturePath" -ForegroundColor Green

# --- Restore script ------------------------------------------------------------
if ($CreateRestoreScript) {
    $restore = @'
<#
.SYNOPSIS
    Restores the user environment captured by Export-UserEnvironment.ps1.
.DESCRIPTION
    Reapplies mapped drives and network printers from user-environment.json in this folder,
    and copies back desktop shortcuts. Run as the user whose environment is being restored.
.NOTES
    Generated by Export-UserEnvironment.ps1 (PowerShell Tool Box).
    Local (non-network) printers and Outlook profiles are not recreated automatically.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$SkipDrives,
    [switch]$SkipPrinters,
    [switch]$SkipShortcuts
)

$capturePath = Join-Path $PSScriptRoot 'user-environment.json'
if (-not (Test-Path -LiteralPath $capturePath)) { throw "Capture file not found: $capturePath" }

$capture = Get-Content -LiteralPath $capturePath -Raw | ConvertFrom-Json
Write-Host "Restoring the environment captured from $($capture.ComputerName) on $($capture.CapturedOn)" -ForegroundColor Cyan

if (-not $SkipDrives) {
    foreach ($drive in $capture.MappedDrives) {
        $letter = $drive.DriveLetter -replace ':', ''
        if (Get-PSDrive -Name $letter -ErrorAction SilentlyContinue) {
            Write-Warning "Drive $letter`: is already in use; skipping."
            continue
        }
        if ($PSCmdlet.ShouldProcess("$letter`: -> $($drive.RemotePath)", 'Map network drive')) {
            try {
                New-PSDrive -Name $letter -PSProvider FileSystem -Root $drive.RemotePath -Persist -Scope Global -ErrorAction Stop | Out-Null
                Write-Host "  Mapped $letter`: -> $($drive.RemotePath)" -ForegroundColor Green
            }
            catch { Write-Warning "  Could not map $letter`: - $($_.Exception.Message)" }
        }
    }
}

if (-not $SkipPrinters) {
    foreach ($printer in ($capture.Printers | Where-Object { $_.Network -and $_.Name -like '\\*' })) {
        if ($PSCmdlet.ShouldProcess($printer.Name, 'Add network printer')) {
            try {
                Add-Printer -ConnectionName $printer.Name -ErrorAction Stop
                Write-Host "  Added printer $($printer.Name)" -ForegroundColor Green
                if ($printer.Default) {
                    (Get-CimInstance -ClassName Win32_Printer -Filter "Name='$($printer.Name -replace '\\','\\\\')'" |
                        Invoke-CimMethod -MethodName SetDefaultPrinter) | Out-Null
                }
            }
            catch { Write-Warning "  Could not add $($printer.Name) - $($_.Exception.Message)" }
        }
    }
}

if (-not $SkipShortcuts) {
    $shortcutDir = Join-Path $PSScriptRoot 'DesktopShortcuts'
    if (Test-Path -LiteralPath $shortcutDir) {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if ($PSCmdlet.ShouldProcess($desktop, 'Restore desktop shortcuts')) {
            Copy-Item -Path "$shortcutDir\*.lnk" -Destination $desktop -Force -ErrorAction SilentlyContinue
            Write-Host '  Desktop shortcuts restored.' -ForegroundColor Green
        }
    }
}

Write-Host 'Restore complete. Outlook profiles and local printers must be recreated manually.' -ForegroundColor Cyan
'@

    $restorePath = Join-Path $Path 'Restore-UserEnvironment.ps1'
    $restore | Set-Content -LiteralPath $restorePath -Encoding utf8
    Write-Host "Restore script: $restorePath" -ForegroundColor Green
}

[pscustomobject]@{
    UserName      = $env:USERNAME
    ComputerName  = $env:COMPUTERNAME
    CapturePath   = $capturePath
    MappedDrives  = @($drives).Count
    Printers      = @($printers).Count
    Shortcuts     = $shortcutCount
    OutlookProfiles = @($outlookProfiles).Count
    Browsers      = (($browsers.Browser) -join ', ')
    RestoreScript = if ($CreateRestoreScript) { Join-Path $Path 'Restore-UserEnvironment.ps1' } else { $null }
    CapturedOn    = Get-Date
}
