<#
.SYNOPSIS
    Pulls recent errors and critical events from the event logs and groups them by source.

.DESCRIPTION
    Reading Event Viewer by hand is slow. This script gathers errors across the logs you
    care about, groups repeats so a single recurring fault does not fill the screen, and
    ranks sources by how often they are complaining.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER LogName
    Logs to search. Default System and Application.

.PARAMETER Hours
    How far back to search. Default 24.

.PARAMETER Level
    Severity levels: Critical, Error, Warning. Default Critical and Error.

.PARAMETER Summary
    Group by source and event ID instead of listing every event.

.PARAMETER MaxEvents
    Cap on events read per log. Default 1000.

.EXAMPLE
    .\Get-EventLogErrors.ps1 -Hours 48 -Summary

.EXAMPLE
    .\Get-EventLogErrors.ps1 -LogName System -Level Critical | Format-List

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [string[]]$LogName = @('System', 'Application'),
    [ValidateRange(1, 8760)][int]$Hours = 24,
    [ValidateSet('Critical', 'Error', 'Warning')][string[]]$Level = @('Critical', 'Error'),
    [switch]$Summary,
    [int]$MaxEvents = 1000
)

begin {
    $levelMap = @{ Critical = 1; Error = 2; Warning = 3 }
    $collected = [System.Collections.Generic.List[object]]::new()
}

process {
    foreach ($computer in $ComputerName) {
        foreach ($log in $LogName) {
            $filter = @{
                LogName   = $log
                Level     = @($Level | ForEach-Object { $levelMap[$_] })
                StartTime = (Get-Date).AddHours(-$Hours)
            }

            $winEventArgs = @{
                FilterHashtable = $filter
                MaxEvents       = $MaxEvents
                ErrorAction     = 'Stop'
            }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $winEventArgs.ComputerName = $computer
            }

            try {
                $events = Get-WinEvent @winEventArgs
            }
            catch {
                if ($_.Exception.Message -match 'No events were found') {
                    Write-Verbose "[$computer/$log] No matching events."
                }
                else {
                    Write-Warning "[$computer/$log] Could not read the log: $($_.Exception.Message)"
                }
                continue
            }

            foreach ($logEvent in $events) {
                $collected.Add([pscustomobject]@{
                    ComputerName = $computer
                    LogName      = $log
                    TimeCreated  = $logEvent.TimeCreated
                    Level        = $logEvent.LevelDisplayName
                    EventId      = $logEvent.Id
                    Source       = $logEvent.ProviderName
                    Message      = ($logEvent.Message -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
                    FullMessage  = $logEvent.Message
                    MachineName  = $logEvent.MachineName
                    UserId       = $logEvent.UserId
                })
            }
        }
    }
}

end {
    if ($Summary) {
        $collected |
            Group-Object ComputerName, Source, EventId |
            Sort-Object Count -Descending |
            ForEach-Object {
                $first = $_.Group[0]
                [pscustomobject]@{
                    ComputerName  = $first.ComputerName
                    Source        = $first.Source
                    EventId       = $first.EventId
                    Level         = $first.Level
                    LogName       = $first.LogName
                    Occurrences   = $_.Count
                    FirstSeen     = ($_.Group | Sort-Object TimeCreated | Select-Object -First 1).TimeCreated
                    LastSeen      = ($_.Group | Sort-Object TimeCreated | Select-Object -Last 1).TimeCreated
                    SampleMessage = $first.Message
                }
            }
    }
    else {
        $collected | Sort-Object TimeCreated -Descending
    }

    $total = $collected.Count
    if ($total) {
        Write-Host "`n$total event(s) found across $($ComputerName.Count) computer(s) in the last $Hours hour(s)." -ForegroundColor Yellow
    }
    else {
        Write-Host "`nNo matching events in the last $Hours hour(s)." -ForegroundColor Green
    }
}
