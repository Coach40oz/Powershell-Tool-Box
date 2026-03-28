<#
.SYNOPSIS
    Disables AD user accounts that haven't logged in for a specified period.
.DESCRIPTION
    Finds and optionally disables accounts with no logon activity beyond a threshold.
    Supports -WhatIf for safe preview.
.PARAMETER DaysInactive
    Number of days since last logon. Default 90.
.PARAMETER SearchBase
    Optional OU to scope the search.
.EXAMPLE
    .\42-Disable-InactiveUsers.ps1 -WhatIf
    .\42-Disable-InactiveUsers.ps1 -DaysInactive 60 -SearchBase "OU=Employees,DC=contoso,DC=com"
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [int]$DaysInactive = 90,
    [string]$SearchBase
)

$cutoff = (Get-Date).AddDays(-$DaysInactive)

$params = @{
    Filter     = { LastLogonTimestamp -lt $cutoff -and Enabled -eq $true }
    Properties = 'LastLogonTimestamp', 'DisplayName', 'Department'
}
if ($SearchBase) { $params.SearchBase = $SearchBase }

$inactiveUsers = Get-ADUser @params

if ($inactiveUsers.Count -eq 0) {
    Write-Host "No inactive users found (threshold: $DaysInactive days)." -ForegroundColor Green
    return
}

Write-Host "Found $($inactiveUsers.Count) inactive user(s):" -ForegroundColor Yellow

foreach ($user in $inactiveUsers) {
    $lastLogon = [datetime]::FromFileTime($user.LastLogonTimestamp)

    if ($PSCmdlet.ShouldProcess("$($user.SamAccountName) (Last logon: $lastLogon)", "Disable account")) {
        Disable-ADAccount -Identity $user.SamAccountName
        Write-Host "  Disabled: $($user.SamAccountName) | $($user.DisplayName) | Last logon: $lastLogon" -ForegroundColor Red
    }
    else {
        Write-Host "  Would disable: $($user.SamAccountName) | $($user.DisplayName) | Last logon: $lastLogon" -ForegroundColor Yellow
    }
}
