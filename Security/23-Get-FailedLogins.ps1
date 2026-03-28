<#
.SYNOPSIS
    Retrieves recent failed login attempts from the Security event log.
.DESCRIPTION
    Queries Event ID 4625 (failed logon) to identify potential brute-force or unauthorized access attempts.
.PARAMETER Hours
    Number of hours to look back. Default 24.
.PARAMETER Top
    Maximum number of events to return. Default 50.
.EXAMPLE
    .\23-Get-FailedLogins.ps1
    .\23-Get-FailedLogins.ps1 -Hours 48 -Top 100
#>

param(
    [int]$Hours = 24,
    [int]$Top = 50
)

$startTime = (Get-Date).AddHours(-$Hours)

$events = Get-WinEvent -FilterHashtable @{
    LogName   = 'Security'
    Id        = 4625
    StartTime = $startTime
} -MaxEvents $Top -ErrorAction SilentlyContinue

if (-not $events) {
    Write-Host "No failed login events found in the last $Hours hours." -ForegroundColor Green
    return
}

Write-Host "Found $($events.Count) failed login event(s):" -ForegroundColor Yellow

$events | ForEach-Object {
    $xml = [xml]$_.ToXml()
    $data = $xml.Event.EventData.Data

    [PSCustomObject]@{
        Time        = $_.TimeCreated
        Account     = ($data | Where-Object { $_.Name -eq 'TargetUserName' }).'#text'
        Source_IP   = ($data | Where-Object { $_.Name -eq 'IpAddress' }).'#text'
        Workstation = ($data | Where-Object { $_.Name -eq 'WorkstationName' }).'#text'
        FailReason  = ($data | Where-Object { $_.Name -eq 'SubStatus' }).'#text'
    }
} | Format-Table -AutoSize
