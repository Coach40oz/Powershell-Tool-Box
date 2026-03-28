<#
.SYNOPSIS
    Finds computer accounts that haven't logged in within a specified number of days.
.DESCRIPTION
    Identifies stale machine accounts in AD that may need cleanup or investigation.
.PARAMETER DaysInactive
    Number of days since last logon to consider stale. Default 90.
.EXAMPLE
    .\13-Get-StaleComputers.ps1
    .\13-Get-StaleComputers.ps1 -DaysInactive 60
#>

param(
    [int]$DaysInactive = 90
)

$cutoff = (Get-Date).AddDays(-$DaysInactive)

Get-ADComputer -Filter { LastLogonTimestamp -lt $cutoff } -Properties LastLogonTimestamp, OperatingSystem, Description |
    Select-Object Name,
        OperatingSystem,
        Description,
        @{N='LastLogon'; E={[datetime]::FromFileTime($_.LastLogonTimestamp)}},
        DistinguishedName |
    Sort-Object LastLogon |
    Format-Table -AutoSize
