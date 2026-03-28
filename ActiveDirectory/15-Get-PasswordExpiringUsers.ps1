<#
.SYNOPSIS
    Finds users whose passwords will expire within a specified number of days.
.DESCRIPTION
    Helps proactively notify users or take action before password expiration causes lockouts.
.PARAMETER DaysUntilExpiry
    Number of days to look ahead. Default 14.
.EXAMPLE
    .\15-Get-PasswordExpiringUsers.ps1
    .\15-Get-PasswordExpiringUsers.ps1 -DaysUntilExpiry 7
#>

param(
    [int]$DaysUntilExpiry = 14
)

$policy = Get-ADDefaultDomainPasswordPolicy
$maxAge = $policy.MaxPasswordAge.Days

if ($maxAge -le 0) {
    Write-Host "Password expiration is not enforced in this domain." -ForegroundColor Yellow
    return
}

$warningDate = (Get-Date).AddDays($DaysUntilExpiry)

Get-ADUser -Filter { Enabled -eq $true -and PasswordNeverExpires -eq $false } `
    -Properties PasswordLastSet, DisplayName, EmailAddress |
    Where-Object {
        $_.PasswordLastSet -and
        ($_.PasswordLastSet.AddDays($maxAge)) -le $warningDate
    } |
    Select-Object SamAccountName, DisplayName, EmailAddress,
        @{N='PasswordLastSet'; E={$_.PasswordLastSet}},
        @{N='ExpiresOn'; E={$_.PasswordLastSet.AddDays($maxAge)}},
        @{N='DaysLeft'; E={[math]::Round(($_.PasswordLastSet.AddDays($maxAge) - (Get-Date)).TotalDays, 0)}} |
    Sort-Object DaysLeft |
    Format-Table -AutoSize
