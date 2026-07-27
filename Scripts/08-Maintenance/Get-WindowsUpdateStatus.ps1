<#
.SYNOPSIS
    Reports available and recently installed Windows updates, plus update service health.

.DESCRIPTION
    Uses the Windows Update COM API directly so no extra module is required. Shows what is
    pending, how long it has been pending, what was installed recently, and whether the
    update service is actually configured and working.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER IncludeInstalled
    Also list updates installed in the recent history.

.PARAMETER HistoryCount
    Number of installed updates to report. Default 20.

.PARAMETER SecurityOnly
    Only report pending updates classified as security updates.

.EXAMPLE
    .\Get-WindowsUpdateStatus.ps1

.EXAMPLE
    .\Get-WindowsUpdateStatus.ps1 -ComputerName (Get-Content .\servers.txt) -SecurityOnly

.NOTES
    Part of the PowerShell Tool Box. Searching for updates requires elevation and can take
    a minute or two per machine.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$IncludeInstalled,
    [int]$HistoryCount = 20,
    [switch]$SecurityOnly
)

begin {
    $query = {
        param($WithInstalled, $Count, $SecOnly)

        $results = [System.Collections.Generic.List[object]]::new()

        try {
            $session  = New-Object -ComObject Microsoft.Update.Session
            $searcher = $session.CreateUpdateSearcher()
        }
        catch {
            throw "Could not create the Windows Update session: $($_.Exception.Message)"
        }

        # --- Service configuration ---
        $auKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
        $wuServer = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' `
            -Name WUServer -ErrorAction SilentlyContinue).WUServer
        $auOptions = (Get-ItemProperty -Path $auKey -Name AUOptions -ErrorAction SilentlyContinue).AUOptions

        $results.Add([pscustomobject]@{
            ComputerName = $env:COMPUTERNAME
            RecordType   = 'Configuration'
            Title        = 'Windows Update configuration'
            Classification = $null
            KbArticle    = $null
            Severity     = $null
            IsDownloaded = $null
            PublishedOn  = $null
            InstalledOn  = $null
            Result       = $(
                $source = if ($wuServer) { "WSUS: $wuServer" } else { 'Microsoft Update (no WSUS configured)' }
                $auText = switch ($auOptions) {
                    2 { 'notify before download' } 3 { 'download, notify before install' }
                    4 { 'download and install automatically' } 5 { 'local admin chooses' }
                    default { 'not set by policy' }
                }
                "$source; automatic updates: $auText"
            )
            AgeDays      = $null
            RebootRequired = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        })

        # --- Pending updates ---
        try {
            $search = $searcher.Search('IsInstalled=0 and IsHidden=0')

            foreach ($update in $search.Updates) {
                $classification = ($update.Categories | ForEach-Object { $_.Name }) -join ', '
                if ($SecOnly -and $classification -notmatch 'Security') { continue }

                $kb = ($update.KBArticleIDs | ForEach-Object { "KB$_" }) -join ', '
                $published = try { $update.LastDeploymentChangeTime } catch { $null }

                $results.Add([pscustomobject]@{
                    ComputerName   = $env:COMPUTERNAME
                    RecordType     = 'Pending'
                    Title          = $update.Title
                    Classification = $classification
                    KbArticle      = $kb
                    Severity       = $update.MsrcSeverity
                    IsDownloaded   = $update.IsDownloaded
                    PublishedOn    = $published
                    InstalledOn    = $null
                    Result         = 'Not installed'
                    AgeDays        = if ($published) { [math]::Round(((Get-Date) - $published).TotalDays, 0) } else { $null }
                    RebootRequired = $update.InstallationBehavior.RebootBehavior -ne 0
                })
            }
        }
        catch {
            Write-Warning "Update search failed: $($_.Exception.Message)"
        }

        # --- Installation history ---
        if ($WithInstalled) {
            try {
                $total = $searcher.GetTotalHistoryCount()
                if ($total -gt 0) {
                    $take = [math]::Min($Count, $total)
                    foreach ($entry in $searcher.QueryHistory(0, $take)) {
                        $resultText = switch ($entry.ResultCode) {
                            1 { 'In progress' } 2 { 'Succeeded' } 3 { 'Succeeded with errors' }
                            4 { 'Failed' } 5 { 'Aborted' } default { "Code $($entry.ResultCode)" }
                        }

                        $results.Add([pscustomobject]@{
                            ComputerName   = $env:COMPUTERNAME
                            RecordType     = 'Installed'
                            Title          = $entry.Title
                            Classification = $null
                            KbArticle      = if ($entry.Title -match '(KB\d+)') { $Matches[1] } else { $null }
                            Severity       = $null
                            IsDownloaded   = $true
                            PublishedOn    = $null
                            InstalledOn    = $entry.Date
                            Result         = $resultText
                            AgeDays        = [math]::Round(((Get-Date) - $entry.Date).TotalDays, 0)
                            RebootRequired = $null
                        })
                    }
                }
            }
            catch { Write-Warning "History query failed: $($_.Exception.Message)" }
        }

        $results
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
                & $query $IncludeInstalled.IsPresent $HistoryCount $SecurityOnly.IsPresent
            }
            else {
                Invoke-Command -ComputerName $computer -ScriptBlock $query `
                    -ArgumentList $IncludeInstalled.IsPresent, $HistoryCount, $SecurityOnly.IsPresent -ErrorAction Stop
            }
        }
        catch {
            Write-Warning "[$computer] Update query failed: $($_.Exception.Message)"
        }
    }
}
