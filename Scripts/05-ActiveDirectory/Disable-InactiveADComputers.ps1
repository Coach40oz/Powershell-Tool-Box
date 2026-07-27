<#
.SYNOPSIS
    Finds stale computer accounts in Active Directory and optionally disables them.

.DESCRIPTION
    Computer accounts for machines that were reimaged, retired or lost accumulate quietly
    and remain valid domain identities. This script finds accounts whose password has not
    been reset within the threshold (machines change it every 30 days by default), and can
    disable them, move them to a holding OU and stamp a description for audit.

.PARAMETER DaysInactive
    Days since the computer account password was last set. Default 120.

.PARAMETER SearchBase
    Distinguished name of an OU to limit the search to.

.PARAMETER Disable
    Actually disable the accounts found. Without this the script only reports.

.PARAMETER MoveToOU
    Distinguished name of an OU to move disabled accounts into.

.PARAMETER ExcludeServers
    Skip accounts whose operating system contains 'Server'.

.EXAMPLE
    .\Disable-InactiveADComputers.ps1 -DaysInactive 180

.EXAMPLE
    .\Disable-InactiveADComputers.ps1 -DaysInactive 180 -Disable -MoveToOU 'OU=Disabled,DC=corp,DC=local' -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT).
    Always run without -Disable first and review the list; machines that were switched off
    for a long holiday will appear here too.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [ValidateRange(30, 3650)][int]$DaysInactive = 120,
    [string]$SearchBase,
    [switch]$Disable,
    [string]$MoveToOU,
    [switch]$ExcludeServers
)

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw 'The ActiveDirectory module is not installed. Install RSAT first.'
}
Import-Module ActiveDirectory -ErrorAction Stop

if ($MoveToOU) {
    try { $null = Get-ADOrganizationalUnit -Identity $MoveToOU -ErrorAction Stop }
    catch { throw "Destination OU not found: $MoveToOU" }
}

$cutoff = (Get-Date).AddDays(-$DaysInactive)

$searchArgs = @{
    Filter      = 'Enabled -eq $true'
    Properties  = @('PasswordLastSet', 'LastLogonDate', 'OperatingSystem',
                    'OperatingSystemVersion', 'whenCreated', 'Description', 'IPv4Address')
    ErrorAction = 'Stop'
}
if ($SearchBase) { $searchArgs.SearchBase = $SearchBase }

Write-Verbose "Finding computer accounts with no password reset since $cutoff..."
$computers = Get-ADComputer @searchArgs

foreach ($computer in $computers) {
    if ($ExcludeServers -and $computer.OperatingSystem -like '*Server*') { continue }

    $lastContact = if ($computer.PasswordLastSet) { $computer.PasswordLastSet } else { $computer.whenCreated }
    if ($lastContact -ge $cutoff) { continue }

    $action = 'Reported only'

    if ($Disable) {
        if ($PSCmdlet.ShouldProcess($computer.Name, 'Disable stale computer account')) {
            try {
                Set-ADComputer -Identity $computer.DistinguishedName -Enabled $false `
                    -Description ("Disabled by PSToolBox {0}; inactive since {1:yyyy-MM-dd}" -f (Get-Date -Format 'yyyy-MM-dd'), $lastContact) `
                    -ErrorAction Stop
                $action = 'Disabled'

                if ($MoveToOU) {
                    Move-ADObject -Identity $computer.DistinguishedName -TargetPath $MoveToOU -ErrorAction Stop
                    $action = 'Disabled and moved'
                }
            }
            catch {
                Write-Warning "Failed on '$($computer.Name)': $($_.Exception.Message)"
                $action = "Failed: $($_.Exception.Message)"
            }
        }
        else { $action = 'WhatIf' }
    }

    [pscustomobject]@{
        Name              = $computer.Name
        Enabled           = $computer.Enabled
        OperatingSystem   = $computer.OperatingSystem
        OSVersion         = $computer.OperatingSystemVersion
        PasswordLastSet   = $computer.PasswordLastSet
        LastLogonDate     = $computer.LastLogonDate
        DaysInactive      = [math]::Round(((Get-Date) - $lastContact).TotalDays, 0)
        Created           = $computer.whenCreated
        IPv4Address       = $computer.IPv4Address
        Action            = $action
        DistinguishedName = $computer.DistinguishedName
    }
}
