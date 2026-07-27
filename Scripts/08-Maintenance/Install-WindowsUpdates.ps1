<#
.SYNOPSIS
    Downloads and installs pending Windows updates, with control over reboots.

.DESCRIPTION
    Drives the Windows Update COM API to accept EULAs, download and install. Supports
    filtering to security updates only, excluding specific KBs, and deciding what happens
    about the reboot afterwards. Reports each update's result rather than a single
    pass/fail for the batch.

.PARAMETER SecurityOnly
    Only install updates classified as Security or Critical.

.PARAMETER ExcludeKB
    KB numbers to skip, e.g. 'KB5001234'.

.PARAMETER IncludeOptional
    Also install optional and driver updates. Off by default.

.PARAMETER AutoReboot
    Reboot automatically if any installed update requires it.

.PARAMETER MaxUpdates
    Cap on how many updates to install in this run. Default 0 (no limit).

.EXAMPLE
    .\Install-WindowsUpdates.ps1 -SecurityOnly -WhatIf

.EXAMPLE
    .\Install-WindowsUpdates.ps1 -ExcludeKB KB5001234 -AutoReboot

.NOTES
    Part of the PowerShell Tool Box. Must be run locally in an elevated session: the
    Windows Update API refuses remote installation by design, so schedule this as a task
    or run it through PowerShell remoting on the target itself.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [switch]$SecurityOnly,
    [string[]]$ExcludeKB,
    [switch]$IncludeOptional,
    [switch]$AutoReboot,
    [int]$MaxUpdates = 0
)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'This script must be run from an elevated PowerShell session.'
}

try {
    $session  = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
}
catch {
    throw "Could not create the Windows Update session: $($_.Exception.Message)"
}

Write-Host 'Searching for updates...' -ForegroundColor Cyan
$criteria = if ($IncludeOptional) { 'IsInstalled=0 and IsHidden=0' }
            else { 'IsInstalled=0 and IsHidden=0 and Type=''Software''' }

try {
    $searchResult = $searcher.Search($criteria)
}
catch {
    throw "Update search failed: $($_.Exception.Message)"
}

if ($searchResult.Updates.Count -eq 0) {
    Write-Host 'No pending updates.' -ForegroundColor Green
    return
}

Write-Host "$($searchResult.Updates.Count) update(s) found." -ForegroundColor Cyan

# --- Build the install collection ---------------------------------------------
$toInstall = New-Object -ComObject Microsoft.Update.UpdateColl
$plan      = [System.Collections.Generic.List[object]]::new()
$selected  = 0

foreach ($update in $searchResult.Updates) {
    $classification = ($update.Categories | ForEach-Object { $_.Name }) -join ', '
    $kbs = ($update.KBArticleIDs | ForEach-Object { "KB$_" })

    $skipReason = $null
    if ($SecurityOnly -and $classification -notmatch 'Security|Critical') {
        $skipReason = 'Not a security or critical update'
    }
    elseif ($ExcludeKB -and ($kbs | Where-Object { $ExcludeKB -contains $_ })) {
        $skipReason = 'Excluded by -ExcludeKB'
    }
    elseif ($MaxUpdates -gt 0 -and $selected -ge $MaxUpdates) {
        $skipReason = "Beyond the -MaxUpdates limit of $MaxUpdates"
    }

    if (-not $skipReason) {
        if (-not $update.EulaAccepted) {
            try { $update.AcceptEula() }
            catch { $skipReason = "Could not accept the EULA: $($_.Exception.Message)" }
        }
    }

    if (-not $skipReason) {
        [void]$toInstall.Add($update)
        $selected++
    }

    $plan.Add([pscustomobject]@{
        Title          = $update.Title
        KbArticle      = ($kbs -join ', ')
        Classification = $classification
        Severity       = $update.MsrcSeverity
        SizeMB         = [math]::Round($update.MaxDownloadSize / 1MB, 2)
        Selected       = (-not $skipReason)
        SkipReason     = $skipReason
        Result         = $null
    })
}

$plan | Where-Object Selected | ForEach-Object {
    Write-Host "  + $($_.Title)" -ForegroundColor Green
}
$plan | Where-Object { -not $_.Selected } | ForEach-Object {
    Write-Verbose "  - $($_.Title) [$($_.SkipReason)]"
}

if ($toInstall.Count -eq 0) {
    Write-Host 'Nothing selected for installation after filtering.' -ForegroundColor Yellow
    return $plan
}

if (-not $PSCmdlet.ShouldProcess($env:COMPUTERNAME, "Install $($toInstall.Count) update(s)")) {
    return $plan
}

# --- Download ------------------------------------------------------------------
Write-Host "Downloading $($toInstall.Count) update(s)..." -ForegroundColor Cyan
try {
    $downloader = $session.CreateUpdateDownloader()
    $downloader.Updates = $toInstall
    $downloadResult = $downloader.Download()
    Write-Verbose "Download result code: $($downloadResult.ResultCode)"
}
catch {
    throw "Download failed: $($_.Exception.Message)"
}

# --- Install -------------------------------------------------------------------
Write-Host 'Installing...' -ForegroundColor Cyan
try {
    $installer = $session.CreateUpdateInstaller()
    $installer.Updates = $toInstall
    $installResult = $installer.Install()
}
catch {
    throw "Installation failed: $($_.Exception.Message)"
}

$resultText = @{
    0 = 'Not started'; 1 = 'In progress'; 2 = 'Succeeded'
    3 = 'Succeeded with errors'; 4 = 'Failed'; 5 = 'Aborted'
}

for ($i = 0; $i -lt $toInstall.Count; $i++) {
    $updateResult = $installResult.GetUpdateResult($i)
    $title = $toInstall.Item($i).Title
    $planEntry = $plan | Where-Object { $_.Title -eq $title } | Select-Object -First 1
    if ($planEntry) {
        $planEntry.Result = $resultText[[int]$updateResult.ResultCode]
    }
}

$plan

$rebootNeeded = $installResult.RebootRequired
Write-Host ("`nInstallation finished. Overall result: {0}" -f $resultText[[int]$installResult.ResultCode]) `
    -ForegroundColor $(if ($installResult.ResultCode -eq 2) { 'Green' } else { 'Yellow' })

if ($rebootNeeded) {
    Write-Warning 'A reboot is required to complete the installation.'
    if ($AutoReboot -and $PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Restart computer')) {
        Write-Host 'Rebooting in 60 seconds. Press Ctrl+C to cancel.' -ForegroundColor Yellow
        Start-Sleep -Seconds 60
        Restart-Computer -Force
    }
}
