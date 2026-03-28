<#
.SYNOPSIS
    Exports a summary of critical and error events from key Windows event logs.
.DESCRIPTION
    Pulls recent error and critical events from System, Application, and Security logs
    and exports them to a CSV for review.
.PARAMETER Hours
    Number of hours to look back. Default 24.
.PARAMETER OutputPath
    CSV output path. Default is the current directory.
.EXAMPLE
    .\29-Export-EventLogSummary.ps1
    .\29-Export-EventLogSummary.ps1 -Hours 72 -OutputPath "C:\Reports"
#>

param(
    [int]$Hours = 24,
    [string]$OutputPath = "."
)

$startTime = (Get-Date).AddHours(-$Hours)
$logNames = @('System', 'Application')

$results = foreach ($logName in $logNames) {
    Get-WinEvent -FilterHashtable @{
        LogName   = $logName
        Level     = 1, 2  # Critical, Error
        StartTime = $startTime
    } -ErrorAction SilentlyContinue | Select-Object `
        @{N='Log'; E={$logName}},
        TimeCreated,
        Id,
        LevelDisplayName,
        ProviderName,
        Message
}

if ($results) {
    $csvFile = Join-Path $OutputPath "EventLogSummary_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $results | Export-Csv -Path $csvFile -NoTypeInformation
    Write-Host "Exported $($results.Count) events to $csvFile" -ForegroundColor Green
}
else {
    Write-Host "No critical/error events found in the last $Hours hours." -ForegroundColor Green
}
