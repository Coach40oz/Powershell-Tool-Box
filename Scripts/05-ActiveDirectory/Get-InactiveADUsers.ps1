<#
.SYNOPSIS
    Finds Active Directory user accounts that have not signed in recently.

.DESCRIPTION
    Identifies dormant accounts using LastLogonDate, separating "never logged on" from
    "logged on once, long ago" and flagging accounts that are still enabled. Dormant enabled
    accounts are one of the most common audit findings, and the easiest to fix.

.PARAMETER DaysInactive
    Days since last logon that make an account inactive. Default 90.

.PARAMETER SearchBase
    Distinguished name of an OU to limit the search to.

.PARAMETER IncludeDisabled
    Include accounts that are already disabled. By default only enabled accounts are shown.

.PARAMETER ExcludeServiceAccounts
    Skip accounts whose name matches svc*, srv* or *service*.

.EXAMPLE
    .\Get-InactiveADUsers.ps1 -DaysInactive 60

.EXAMPLE
    .\Get-InactiveADUsers.ps1 -SearchBase 'OU=Staff,DC=corp,DC=local' |
        Export-Csv .\dormant.csv -NoTypeInformation

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT).
    LastLogonDate replicates on a delay of up to 14 days by design, so treat the dates as
    approximate rather than exact.
#>
[CmdletBinding()]
param(
    [ValidateRange(1, 3650)][int]$DaysInactive = 90,
    [string]$SearchBase,
    [switch]$IncludeDisabled,
    [switch]$ExcludeServiceAccounts
)

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw 'The ActiveDirectory module is not installed. Install RSAT: Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0'
}
Import-Module ActiveDirectory -ErrorAction Stop

$cutoff = (Get-Date).AddDays(-$DaysInactive)

$searchArgs = @{
    Filter     = '*'
    Properties = @('LastLogonDate', 'PasswordLastSet', 'whenCreated', 'Description',
                   'Manager', 'Department', 'Title', 'EmailAddress', 'MemberOf')
    ErrorAction = 'Stop'
}
if ($SearchBase) { $searchArgs.SearchBase = $SearchBase }

Write-Verbose "Searching for users with no logon since $cutoff..."

try {
    $users = Get-ADUser @searchArgs
}
catch {
    throw "AD query failed: $($_.Exception.Message)"
}

foreach ($user in $users) {
    if (-not $IncludeDisabled -and -not $user.Enabled) { continue }
    if ($ExcludeServiceAccounts -and $user.SamAccountName -match '^(svc|srv)|service') { continue }

    $lastLogon = $user.LastLogonDate
    $neverLoggedOn = -not $lastLogon

    # Ignore accounts created recently that simply have not been used yet.
    if ($neverLoggedOn -and $user.whenCreated -gt $cutoff) { continue }
    if (-not $neverLoggedOn -and $lastLogon -ge $cutoff)   { continue }

    $managerName = if ($user.Manager) {
        try { (Get-ADUser -Identity $user.Manager -ErrorAction Stop).Name } catch { $user.Manager }
    } else { $null }

    [pscustomobject]@{
        Name            = $user.Name
        SamAccountName  = $user.SamAccountName
        Enabled         = $user.Enabled
        LastLogonDate   = $lastLogon
        DaysInactive    = if ($lastLogon) { [math]::Round(((Get-Date) - $lastLogon).TotalDays, 0) } else { $null }
        NeverLoggedOn   = $neverLoggedOn
        Created         = $user.whenCreated
        AccountAgeDays  = [math]::Round(((Get-Date) - $user.whenCreated).TotalDays, 0)
        PasswordLastSet = $user.PasswordLastSet
        Department      = $user.Department
        Title           = $user.Title
        EmailAddress    = $user.EmailAddress
        Manager         = $managerName
        GroupCount      = @($user.MemberOf).Count
        Description     = $user.Description
        Recommendation  = if (-not $user.Enabled) { 'Already disabled - consider deleting or archiving' }
                          elseif ($neverLoggedOn) { 'Never used - verify with the requester, then disable' }
                          else { 'Disable, then delete after your retention period' }
        DistinguishedName = $user.DistinguishedName
    }
}
