<#
.SYNOPSIS
    Reports locked-out accounts and traces lockouts back to their source.

.DESCRIPTION
    Lists currently locked accounts, then reads event 4740 from the PDC emulator's security
    log to show which machine caused each lockout. That caller name is usually the answer:
    a stale mapped drive, a phone with an old password, or a service running as the user.

.PARAMETER UserName
    Limit the event search to these accounts.

.PARAMETER Hours
    How far back to search the security log. Default 24.

.PARAMETER IncludeBadPasswordAttempts
    Also report event 4771/4625 bad-password attempts, which precede a lockout.

.EXAMPLE
    .\Get-ADLockoutReport.ps1

.EXAMPLE
    .\Get-ADLockoutReport.ps1 -UserName jdoe -Hours 72

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT) and read
    access to the PDC emulator's security log. Account lockout auditing must be enabled for
    event 4740 to be recorded.
#>
[CmdletBinding()]
param(
    [string[]]$UserName,
    [ValidateRange(1, 720)][int]$Hours = 24,
    [switch]$IncludeBadPasswordAttempts
)

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw 'The ActiveDirectory module is not installed. Install RSAT first.'
}
Import-Module ActiveDirectory -ErrorAction Stop

# --- Currently locked accounts -------------------------------------------------
Write-Verbose 'Querying currently locked-out accounts...'
try {
    $locked = Search-ADAccount -LockedOut -UsersOnly -ErrorAction Stop
}
catch {
    Write-Warning "Could not search for locked accounts: $($_.Exception.Message)"
    $locked = @()
}

foreach ($account in $locked) {
    $details = try {
        Get-ADUser -Identity $account.SamAccountName `
            -Properties LockedOut, badPwdCount, lastBadPasswordAttempt, PasswordLastSet, EmailAddress, Department `
            -ErrorAction Stop
    } catch { $null }

    [pscustomobject]@{
        RecordType        = 'CurrentlyLocked'
        SamAccountName    = $account.SamAccountName
        Name              = $account.Name
        LockedOut         = $true
        BadPasswordCount  = $details.badPwdCount
        LastBadAttempt    = $details.lastBadPasswordAttempt
        PasswordLastSet   = $details.PasswordLastSet
        Department        = $details.Department
        EmailAddress      = $details.EmailAddress
        CallerComputer    = $null
        EventTime         = $null
        DistinguishedName = $account.DistinguishedName
    }
}

# --- Lockout events from the PDC ------------------------------------------------
$pdc = (Get-ADDomain -ErrorAction Stop).PDCEmulator
Write-Verbose "Reading security log on the PDC emulator: $pdc"

$filter = @{
    LogName   = 'Security'
    Id        = 4740
    StartTime = (Get-Date).AddHours(-$Hours)
}

try {
    $events = Get-WinEvent -ComputerName $pdc -FilterHashtable $filter -ErrorAction Stop
}
catch {
    Write-Warning "Could not read lockout events from '$pdc': $($_.Exception.Message)"
    Write-Warning 'Confirm that "Audit Account Lockout" is enabled and that you have log read rights.'
    $events = @()
}

foreach ($logEvent in $events) {
    $xml = [xml]$logEvent.ToXml()
    $target = ($xml.Event.EventData.Data | Where-Object Name -eq 'TargetUserName').'#text'
    $caller = ($xml.Event.EventData.Data | Where-Object Name -eq 'TargetDomainName').'#text'

    if ($UserName -and $UserName -notcontains $target) { continue }

    [pscustomobject]@{
        RecordType        = 'LockoutEvent'
        SamAccountName    = $target
        Name              = $target
        LockedOut         = $null
        BadPasswordCount  = $null
        LastBadAttempt    = $null
        PasswordLastSet   = $null
        Department        = $null
        EmailAddress      = $null
        CallerComputer    = $caller
        EventTime         = $logEvent.TimeCreated
        DistinguishedName = $null
    }
}

# --- Optional: failed logon attempts -------------------------------------------
if ($IncludeBadPasswordAttempts) {
    Write-Verbose 'Reading failed logon events (4625, 4771)...'
    try {
        $badEvents = Get-WinEvent -ComputerName $pdc -FilterHashtable @{
            LogName   = 'Security'
            Id        = 4625, 4771
            StartTime = (Get-Date).AddHours(-$Hours)
        } -ErrorAction Stop -MaxEvents 500

        foreach ($logEvent in $badEvents) {
            $xml    = [xml]$logEvent.ToXml()
            $target = ($xml.Event.EventData.Data | Where-Object Name -in 'TargetUserName' ).'#text'
            $source = ($xml.Event.EventData.Data | Where-Object Name -in 'IpAddress', 'WorkstationName').'#text'

            if ($UserName -and $UserName -notcontains $target) { continue }

            [pscustomobject]@{
                RecordType        = 'BadPassword'
                SamAccountName    = $target
                Name              = $target
                LockedOut         = $null
                BadPasswordCount  = $null
                LastBadAttempt    = $logEvent.TimeCreated
                PasswordLastSet   = $null
                Department        = $null
                EmailAddress      = $null
                CallerComputer    = ($source -join ', ')
                EventTime         = $logEvent.TimeCreated
                DistinguishedName = $null
            }
        }
    }
    catch {
        Write-Warning "Could not read failed logon events: $($_.Exception.Message)"
    }
}
