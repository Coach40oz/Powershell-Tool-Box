<#
.SYNOPSIS
    Retrieves login history for a specific user from the Security event log.
.DESCRIPTION
    Queries Event ID 4624 (successful logon) for a given username to show login patterns.
.PARAMETER Username
    The username to search for.
.PARAMETER Hours
    Number of hours to look back. Default 72.
.PARAMETER MaxEvents
    Maximum events to return. Default 50.
.EXAMPLE
    .\43-Get-UserLoginHistory.ps1 -Username "jsmith"
#>

param(
    [Parameter(Mandatory)]
    [string]$Username,

    [int]$Hours = 72,
    [int]$MaxEvents = 50
)

$startTime = (Get-Date).AddHours(-$Hours)

$events = Get-WinEvent -FilterHashtable @{
    LogName   = 'Security'
    Id        = 4624
    StartTime = $startTime
} -MaxEvents 1000 -ErrorAction SilentlyContinue

$userEvents = $events | Where-Object {
    $xml = [xml]$_.ToXml()
    $targetUser = ($xml.Event.EventData.Data | Where-Object { $_.Name -eq 'TargetUserName' }).'#text'
    $targetUser -eq $Username
} | Select-Object -First $MaxEvents

if (-not $userEvents) {
    Write-Host "No login events found for '$Username' in the last $Hours hours." -ForegroundColor Yellow
    return
}

$userEvents | ForEach-Object {
    $xml = [xml]$_.ToXml()
    $data = $xml.Event.EventData.Data

    [PSCustomObject]@{
        Time        = $_.TimeCreated
        LogonType   = ($data | Where-Object { $_.Name -eq 'LogonType' }).'#text'
        SourceIP    = ($data | Where-Object { $_.Name -eq 'IpAddress' }).'#text'
        Workstation = ($data | Where-Object { $_.Name -eq 'WorkstationName' }).'#text'
    }
} | Format-Table -AutoSize
