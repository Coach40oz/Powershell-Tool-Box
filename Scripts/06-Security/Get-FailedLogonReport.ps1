<#
.SYNOPSIS
    Reports failed sign-in attempts from the Security event log.

.DESCRIPTION
    Parses event 4625 (and optionally 4624 successes) into readable objects: which account,
    from which workstation or IP, using which logon type, and why it failed. Groups repeated
    attempts so a password-spray pattern is visible rather than buried in thousands of rows.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER Hours
    How far back to search. Default 24.

.PARAMETER MinimumAttempts
    In -Summary mode, only report sources with at least this many failures. Default 1.

.PARAMETER Summary
    Group by account and source instead of listing every event.

.PARAMETER IncludeSuccessful
    Also include successful logons, useful for spotting a success after many failures.

.EXAMPLE
    .\Get-FailedLogonReport.ps1 -Hours 48 -Summary -MinimumAttempts 5

.EXAMPLE
    .\Get-FailedLogonReport.ps1 -ComputerName DC01 | Where-Object LogonType -eq 'Network'

.NOTES
    Part of the PowerShell Tool Box. Requires log read rights and that logon auditing is
    enabled. Defensive monitoring use.
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [ValidateRange(1, 8760)][int]$Hours = 24,
    [int]$MinimumAttempts = 1,
    [switch]$Summary,
    [switch]$IncludeSuccessful
)

$logonTypes = @{
    2  = 'Interactive (console)'
    3  = 'Network (share/RPC)'
    4  = 'Batch (scheduled task)'
    5  = 'Service'
    7  = 'Unlock'
    8  = 'NetworkCleartext'
    9  = 'NewCredentials (runas)'
    10 = 'RemoteInteractive (RDP)'
    11 = 'CachedInteractive'
}

$failureReasons = @{
    '0xC0000064' = 'Account does not exist'
    '0xC000006A' = 'Wrong password'
    '0xC000006D' = 'Bad user name or password'
    '0xC000006E' = 'Account restriction (hours, workstation)'
    '0xC000006F' = 'Outside permitted logon hours'
    '0xC0000070' = 'Workstation restriction'
    '0xC0000071' = 'Password expired'
    '0xC0000072' = 'Account disabled'
    '0xC0000133' = 'Clock skew between client and DC'
    '0xC0000193' = 'Account expired'
    '0xC0000224' = 'Password must change at next logon'
    '0xC0000234' = 'Account locked out'
}

$eventIds = if ($IncludeSuccessful) { 4625, 4624 } else { 4625 }
$allEvents = [System.Collections.Generic.List[object]]::new()

foreach ($computer in $ComputerName) {
    Write-Verbose "Reading Security log on $computer..."

    $filter = @{
        LogName   = 'Security'
        Id        = $eventIds
        StartTime = (Get-Date).AddHours(-$Hours)
    }

    $winEventArgs = @{ FilterHashtable = $filter; ErrorAction = 'Stop' }
    if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
        $winEventArgs.ComputerName = $computer
    }

    try {
        $events = Get-WinEvent @winEventArgs
    }
    catch {
        if ($_.Exception.Message -match 'No events were found') {
            Write-Verbose "[$computer] No matching events in the period."
            continue
        }
        Write-Warning "[$computer] Could not read the Security log: $($_.Exception.Message)"
        continue
    }

    foreach ($logEvent in $events) {
        $xml  = [xml]$logEvent.ToXml()
        $data = @{}
        foreach ($item in $xml.Event.EventData.Data) { $data[$item.Name] = $item.'#text' }

        $typeCode = [int]($data['LogonType'])
        $status   = $data['Status']
        $subStatus= $data['SubStatus']

        $reasonCode = if ($subStatus -and $subStatus -ne '0x0') { $subStatus } else { $status }

        $allEvents.Add([pscustomobject]@{
            ComputerName = $computer
            TimeCreated  = $logEvent.TimeCreated
            EventId      = $logEvent.Id
            Result       = if ($logEvent.Id -eq 4625) { 'Failed' } else { 'Success' }
            Account      = $data['TargetUserName']
            Domain       = $data['TargetDomainName']
            LogonType    = if ($logonTypes.ContainsKey($typeCode)) { $logonTypes[$typeCode] } else { "Type $typeCode" }
            LogonTypeId  = $typeCode
            SourceWorkstation = $data['WorkstationName']
            SourceIp     = $data['IpAddress']
            SourcePort   = $data['IpPort']
            Process      = $data['ProcessName']
            FailureReason= if ($failureReasons.ContainsKey($reasonCode)) { $failureReasons[$reasonCode] }
                           elseif ($logEvent.Id -eq 4624) { 'N/A (successful)' }
                           else { "Status $reasonCode" }
        })
    }
}

if ($Summary) {
    $allEvents |
        Where-Object Result -eq 'Failed' |
        Group-Object Account, SourceIp, SourceWorkstation |
        Where-Object Count -ge $MinimumAttempts |
        ForEach-Object {
            $first = $_.Group[0]
            [pscustomobject]@{
                Account           = $first.Account
                SourceWorkstation = $first.SourceWorkstation
                SourceIp          = $first.SourceIp
                FailureCount      = $_.Count
                FirstAttempt      = ($_.Group | Sort-Object TimeCreated | Select-Object -First 1).TimeCreated
                LastAttempt       = ($_.Group | Sort-Object TimeCreated | Select-Object -Last 1).TimeCreated
                LogonTypes        = (($_.Group.LogonType | Sort-Object -Unique) -join ', ')
                Reasons           = (($_.Group.FailureReason | Sort-Object -Unique) -join ', ')
                ComputerName      = $first.ComputerName
            }
        } | Sort-Object FailureCount -Descending
}
else {
    $allEvents | Sort-Object TimeCreated -Descending
}
