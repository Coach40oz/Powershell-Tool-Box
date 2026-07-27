<#
.SYNOPSIS
    Builds a logon and logoff history for a machine from the Security event log.

.DESCRIPTION
    Pairs logon events (4624) with their matching logoff (4634/4647) using the logon ID, so
    you get sessions with durations rather than a wall of individual events. Useful for
    attendance questions, shared-machine usage, and incident timelines.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER UserName
    Filter to specific accounts.

.PARAMETER Days
    How far back to search. Default 7.

.PARAMETER LogonType
    Which logon types to include. Default Interactive and RemoteInteractive.

.PARAMETER IncludeSystemAccounts
    Include machine and service accounts, which are normally noise.

.EXAMPLE
    .\Get-UserLogonHistory.ps1 -Days 30 -UserName jdoe

.EXAMPLE
    .\Get-UserLogonHistory.ps1 -ComputerName SHARED01 -LogonType RemoteInteractive |
        Sort-Object LogonTime -Descending

.NOTES
    Part of the PowerShell Tool Box. Requires log read rights and logon auditing enabled.
    History only goes back as far as the Security log retains; increase the log size if you
    need a longer window.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [string[]]$UserName,
    [ValidateRange(1, 365)][int]$Days = 7,
    [ValidateSet('Interactive', 'Network', 'Batch', 'Service', 'Unlock', 'RemoteInteractive', 'CachedInteractive')]
    [string[]]$LogonType = @('Interactive', 'RemoteInteractive'),
    [switch]$IncludeSystemAccounts
)

begin {
    $typeNumbers = @{
        Interactive = 2; Network = 3; Batch = 4; Service = 5
        Unlock = 7; RemoteInteractive = 10; CachedInteractive = 11
    }
    $wantedTypes = $LogonType | ForEach-Object { $typeNumbers[$_] }
    $typeNames   = @{ 2 = 'Interactive'; 3 = 'Network'; 4 = 'Batch'; 5 = 'Service'
                      7 = 'Unlock'; 10 = 'RemoteInteractive'; 11 = 'CachedInteractive' }
}

process {
    foreach ($computer in $ComputerName) {
        Write-Verbose "[$computer] Reading logon events..."

        $winEventArgs = @{
            FilterHashtable = @{
                LogName   = 'Security'
                Id        = 4624, 4634, 4647
                StartTime = (Get-Date).AddDays(-$Days)
            }
            ErrorAction = 'Stop'
        }
        if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
            $winEventArgs.ComputerName = $computer
        }

        try {
            $events = Get-WinEvent @winEventArgs
        }
        catch {
            if ($_.Exception.Message -match 'No events were found') {
                Write-Verbose "[$computer] No logon events in the period."
            }
            else {
                Write-Warning "[$computer] Could not read the Security log: $($_.Exception.Message)"
            }
            continue
        }

        # Index logoffs by logon ID so each logon can find its pair.
        $logoffs = @{}
        $logons  = [System.Collections.Generic.List[object]]::new()

        foreach ($logEvent in $events) {
            $xml  = [xml]$logEvent.ToXml()
            $data = @{}
            foreach ($item in $xml.Event.EventData.Data) { $data[$item.Name] = $item.'#text' }

            if ($logEvent.Id -in 4634, 4647) {
                $id = $data['TargetLogonId']
                if ($id -and -not $logoffs.ContainsKey($id)) { $logoffs[$id] = $logEvent.TimeCreated }
                continue
            }

            $type = [int]$data['LogonType']
            if ($wantedTypes -notcontains $type) { continue }

            $account = $data['TargetUserName']
            if (-not $IncludeSystemAccounts) {
                if ($account -match '\$$' -or
                    $account -in 'SYSTEM', 'LOCAL SERVICE', 'NETWORK SERVICE', 'ANONYMOUS LOGON', 'DWM-1', 'UMFD-0', 'UMFD-1') {
                    continue
                }
            }
            if ($UserName -and $UserName -notcontains $account) { continue }

            $logons.Add([pscustomobject]@{
                LogonId     = $data['TargetLogonId']
                TimeCreated = $logEvent.TimeCreated
                Account     = $account
                Domain      = $data['TargetDomainName']
                LogonType   = $type
                Workstation = $data['WorkstationName']
                SourceIp    = $data['IpAddress']
                Process     = $data['ProcessName']
                AuthPackage = $data['AuthenticationPackageName']
            })
        }

        foreach ($logon in $logons) {
            $logoffTime = $logoffs[$logon.LogonId]
            $duration = if ($logoffTime) { $logoffTime - $logon.TimeCreated } else { $null }

            [pscustomobject]@{
                ComputerName    = $computer
                Account         = "$($logon.Domain)\$($logon.Account)"
                LogonTime       = $logon.TimeCreated
                LogoffTime      = $logoffTime
                DurationMinutes = if ($duration) { [math]::Round($duration.TotalMinutes, 1) } else { $null }
                DurationText    = if ($duration) { '{0}h {1}m' -f [int]$duration.TotalHours, $duration.Minutes }
                                  else { 'Still signed in or logoff not recorded' }
                LogonType       = if ($typeNames.ContainsKey($logon.LogonType)) { $typeNames[$logon.LogonType] } else { "Type $($logon.LogonType)" }
                Workstation     = $logon.Workstation
                SourceIp        = if ($logon.SourceIp -in '-', '::1', '127.0.0.1') { 'Local' } else { $logon.SourceIp }
                AuthPackage     = $logon.AuthPackage
                LogonId         = $logon.LogonId
            }
        }
    }
}
