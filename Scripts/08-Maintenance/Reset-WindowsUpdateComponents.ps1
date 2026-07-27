<#
.SYNOPSIS
    Resets the Windows Update components to fix a stuck or failing update client.

.DESCRIPTION
    The standard fix for "updates fail with an unhelpful error": stop the update services,
    rename the SoftwareDistribution and catroot2 folders so Windows rebuilds them, re-register
    the update DLLs, and restart the services. Folders are renamed rather than deleted so you
    can roll back if this makes things worse.

.PARAMETER SkipDllRegistration
    Skip re-registering the update DLLs, which is the slowest step and rarely the cause.

.PARAMETER RemoveOldFolders
    Delete previously renamed .bak folders from earlier runs of this script.

.EXAMPLE
    .\Reset-WindowsUpdateComponents.ps1 -WhatIf

.EXAMPLE
    .\Reset-WindowsUpdateComponents.ps1 -RemoveOldFolders

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. The first update scan after this
    reset re-downloads the catalogue and will be slow. Reboot afterwards.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [switch]$SkipDllRegistration,
    [switch]$RemoveOldFolders
)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'This script must be run from an elevated PowerShell session.'
}

$updateServices = @('wuauserv', 'cryptSvc', 'bits', 'msiserver', 'appidsvc')
$steps = [System.Collections.Generic.List[object]]::new()

function Add-Step {
    param($Step, $Success, $Detail)
    $steps.Add([pscustomobject]@{ Step = $Step; Success = $Success; Detail = $Detail })
}

# --- Stop services -------------------------------------------------------------
Write-Host 'Stopping Windows Update services...' -ForegroundColor Cyan
foreach ($serviceName in $updateServices) {
    if (-not $PSCmdlet.ShouldProcess($serviceName, 'Stop service')) { continue }
    try {
        $service = Get-Service -Name $serviceName -ErrorAction Stop
        if ($service.Status -ne 'Stopped') {
            Stop-Service -Name $serviceName -Force -ErrorAction Stop
        }
        Add-Step -Step "Stop $serviceName" -Success $true -Detail 'Stopped'
    }
    catch {
        Add-Step -Step "Stop $serviceName" -Success $false -Detail $_.Exception.Message
    }
}

Start-Sleep -Seconds 3

# --- Rename the cache folders --------------------------------------------------
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$folders = @(
    @{ Path = "$env:SystemRoot\SoftwareDistribution"; Name = 'SoftwareDistribution' }
    @{ Path = "$env:SystemRoot\System32\catroot2";    Name = 'catroot2' }
)

foreach ($folder in $folders) {
    if (-not (Test-Path -LiteralPath $folder.Path)) {
        Add-Step -Step "Rename $($folder.Name)" -Success $true -Detail 'Folder does not exist; nothing to do'
        continue
    }

    $backupName = "$($folder.Name).bak-$stamp"
    if ($PSCmdlet.ShouldProcess($folder.Path, "Rename to $backupName")) {
        try {
            Rename-Item -LiteralPath $folder.Path -NewName $backupName -ErrorAction Stop
            Add-Step -Step "Rename $($folder.Name)" -Success $true -Detail "Renamed to $backupName"
        }
        catch {
            Add-Step -Step "Rename $($folder.Name)" -Success $false -Detail $_.Exception.Message
        }
    }
}

# --- Reset BITS and update security descriptors -------------------------------
if ($PSCmdlet.ShouldProcess('BITS and Windows Update', 'Reset service security descriptors')) {
    try {
        & sc.exe sdset bits 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCLCSWLOCRRC;;;AU)(A;;CCLCSWRPWPDTLOCRRC;;;PU)' 2>&1 | Out-Null
        & sc.exe sdset wuauserv 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCLCSWLOCRRC;;;AU)(A;;CCLCSWRPWPDTLOCRRC;;;PU)' 2>&1 | Out-Null
        Add-Step -Step 'Reset service security descriptors' -Success $true -Detail 'BITS and wuauserv reset to defaults'
    }
    catch {
        Add-Step -Step 'Reset service security descriptors' -Success $false -Detail $_.Exception.Message
    }
}

# --- Re-register the update DLLs -----------------------------------------------
if (-not $SkipDllRegistration) {
    Write-Host 'Re-registering Windows Update DLLs...' -ForegroundColor Cyan

    $dlls = @(
        'atl.dll', 'urlmon.dll', 'mshtml.dll', 'shdocvw.dll', 'browseui.dll'
        'jscript.dll', 'vbscript.dll', 'scrrun.dll', 'msxml.dll', 'msxml3.dll', 'msxml6.dll'
        'actxprxy.dll', 'softpub.dll', 'wintrust.dll', 'dssenh.dll', 'rsaenh.dll'
        'gpkcsp.dll', 'sccbase.dll', 'slbcsp.dll', 'cryptdlg.dll', 'oleaut32.dll'
        'ole32.dll', 'shell32.dll', 'initpki.dll', 'wuapi.dll', 'wuaueng.dll'
        'wuaueng1.dll', 'wucltui.dll', 'wups.dll', 'wups2.dll', 'wuweb.dll'
        'qmgr.dll', 'qmgrprxy.dll', 'wucltux.dll', 'muweb.dll', 'wuwebv.dll'
    )

    if ($PSCmdlet.ShouldProcess('Windows Update DLLs', "Re-register $($dlls.Count) libraries")) {
        $registered = 0
        $skipped    = 0
        foreach ($dll in $dlls) {
            $path = Join-Path "$env:SystemRoot\System32" $dll
            if (-not (Test-Path -LiteralPath $path)) { $skipped++; continue }
            $null = & regsvr32.exe /s $path 2>&1
            if ($LASTEXITCODE -eq 0) { $registered++ } else { $skipped++ }
        }
        Add-Step -Step 'Re-register DLLs' -Success $true -Detail "$registered registered, $skipped skipped or not present"
    }
}

# --- Reset the network stack ---------------------------------------------------
if ($PSCmdlet.ShouldProcess('Network stack', 'Reset Winsock and proxy')) {
    try {
        & netsh winsock reset 2>&1 | Out-Null
        & netsh winhttp reset proxy 2>&1 | Out-Null
        Add-Step -Step 'Reset network stack' -Success $true -Detail 'Winsock and WinHTTP proxy reset'
    }
    catch {
        Add-Step -Step 'Reset network stack' -Success $false -Detail $_.Exception.Message
    }
}

# --- Restart services ----------------------------------------------------------
Write-Host 'Restarting Windows Update services...' -ForegroundColor Cyan
foreach ($serviceName in $updateServices) {
    if (-not $PSCmdlet.ShouldProcess($serviceName, 'Start service')) { continue }
    try {
        Start-Service -Name $serviceName -ErrorAction Stop
        Add-Step -Step "Start $serviceName" -Success $true -Detail 'Started'
    }
    catch {
        Add-Step -Step "Start $serviceName" -Success $false -Detail $_.Exception.Message
    }
}

# --- Clean up old backups ------------------------------------------------------
if ($RemoveOldFolders) {
    $oldBackups = Get-ChildItem -LiteralPath $env:SystemRoot -Directory -Filter 'SoftwareDistribution.bak-*' -ErrorAction SilentlyContinue
    $oldBackups += Get-ChildItem -LiteralPath "$env:SystemRoot\System32" -Directory -Filter 'catroot2.bak-*' -ErrorAction SilentlyContinue

    foreach ($old in ($oldBackups | Where-Object { $_.Name -notlike "*$stamp" })) {
        if ($PSCmdlet.ShouldProcess($old.FullName, 'Remove old backup folder')) {
            try {
                Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction Stop
                Add-Step -Step "Remove $($old.Name)" -Success $true -Detail 'Deleted'
            }
            catch {
                Add-Step -Step "Remove $($old.Name)" -Success $false -Detail $_.Exception.Message
            }
        }
    }
}

$steps

$failed = @($steps | Where-Object { $_.Success -eq $false }).Count
if ($failed) {
    Write-Warning "$failed step(s) failed. Review the Detail column."
}
else {
    Write-Host "`nWindows Update components reset." -ForegroundColor Green
}
Write-Warning 'Reboot the machine, then run a manual update check. The first scan will be slow while the catalogue is rebuilt.'
