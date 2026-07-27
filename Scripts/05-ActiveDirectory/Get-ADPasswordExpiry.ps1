<#
.SYNOPSIS
    Reports when Active Directory user passwords expire and who needs warning.

.DESCRIPTION
    Calculates expiry from the effective password policy, taking fine-grained password
    policies into account where they apply. Flags accounts already expired, expiring soon,
    and those set to never expire, which is usually not intentional.

.PARAMETER DaysUntilExpiry
    Only return accounts expiring within this many days. Default 14. Use 0 for all accounts.

.PARAMETER SearchBase
    Distinguished name of an OU to limit the search to.

.PARAMETER IncludeNeverExpires
    Also list accounts with PasswordNeverExpires set.

.PARAMETER ExpiredOnly
    Return only accounts whose password has already expired.

.EXAMPLE
    .\Get-ADPasswordExpiry.ps1 -DaysUntilExpiry 7

.EXAMPLE
    .\Get-ADPasswordExpiry.ps1 -DaysUntilExpiry 0 -IncludeNeverExpires |
        Where-Object PasswordNeverExpires

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT).
#>
[CmdletBinding()]
param(
    [ValidateRange(0, 3650)][int]$DaysUntilExpiry = 14,
    [string]$SearchBase,
    [switch]$IncludeNeverExpires,
    [switch]$ExpiredOnly
)

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw 'The ActiveDirectory module is not installed. Install RSAT first.'
}
Import-Module ActiveDirectory -ErrorAction Stop

$defaultPolicy = Get-ADDefaultDomainPasswordPolicy -ErrorAction Stop
$defaultMaxAge = $defaultPolicy.MaxPasswordAge

Write-Verbose "Default maximum password age: $($defaultMaxAge.Days) days"

$searchArgs = @{
    Filter      = "Enabled -eq 'True'"
    Properties  = @('PasswordLastSet', 'PasswordNeverExpires', 'PasswordExpired',
                    'EmailAddress', 'Department', 'msDS-UserPasswordExpiryTimeComputed')
    ErrorAction = 'Stop'
}
if ($SearchBase) { $searchArgs.SearchBase = $SearchBase }

foreach ($user in (Get-ADUser @searchArgs)) {

    if ($user.PasswordNeverExpires) {
        if (-not $IncludeNeverExpires) { continue }

        [pscustomobject]@{
            Name                 = $user.Name
            SamAccountName       = $user.SamAccountName
            EmailAddress         = $user.EmailAddress
            Department           = $user.Department
            PasswordLastSet      = $user.PasswordLastSet
            PasswordAgeDays      = if ($user.PasswordLastSet) { [math]::Round(((Get-Date) - $user.PasswordLastSet).TotalDays, 0) } else { $null }
            ExpiryDate           = $null
            DaysUntilExpiry      = $null
            Status               = 'Never expires'
            PasswordNeverExpires = $true
            PolicySource         = 'N/A'
        }
        continue
    }

    # A fine-grained policy, if one applies, overrides the domain default.
    $fgpp = try { Get-ADUserResultantPasswordPolicy -Identity $user -ErrorAction Stop } catch { $null }
    $maxAge = if ($fgpp) { $fgpp.MaxPasswordAge } else { $defaultMaxAge }
    $policySource = if ($fgpp) { $fgpp.Name } else { 'Default domain policy' }

    if ($maxAge -eq [TimeSpan]::Zero) {
        Write-Verbose "Policy for $($user.SamAccountName) has no maximum age; skipping."
        continue
    }

    # Prefer the computed attribute; fall back to PasswordLastSet + MaxAge.
    $expiry = if ($user.'msDS-UserPasswordExpiryTimeComputed' -and
                  $user.'msDS-UserPasswordExpiryTimeComputed' -lt [int64]::MaxValue) {
        [datetime]::FromFileTime($user.'msDS-UserPasswordExpiryTimeComputed')
    }
    elseif ($user.PasswordLastSet) {
        $user.PasswordLastSet.Add($maxAge)
    }
    else { $null }

    if (-not $expiry) { continue }

    $daysLeft = [math]::Round(($expiry - (Get-Date)).TotalDays, 1)

    $status = if     ($daysLeft -lt 0) { 'EXPIRED' }
              elseif ($daysLeft -le 3) { 'Expiring imminently' }
              elseif ($daysLeft -le 7) { 'Expiring this week' }
              else                     { 'OK' }

    if ($ExpiredOnly -and $daysLeft -ge 0) { continue }
    if ($DaysUntilExpiry -gt 0 -and $daysLeft -gt $DaysUntilExpiry) { continue }

    [pscustomobject]@{
        Name                 = $user.Name
        SamAccountName       = $user.SamAccountName
        EmailAddress         = $user.EmailAddress
        Department           = $user.Department
        PasswordLastSet      = $user.PasswordLastSet
        PasswordAgeDays      = if ($user.PasswordLastSet) { [math]::Round(((Get-Date) - $user.PasswordLastSet).TotalDays, 0) } else { $null }
        ExpiryDate           = $expiry
        DaysUntilExpiry      = $daysLeft
        Status               = $status
        PasswordNeverExpires = $false
        PolicySource         = $policySource
    }
}
