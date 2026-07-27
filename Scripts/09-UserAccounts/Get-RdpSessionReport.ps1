<#
.SYNOPSIS
    Reports Remote Desktop sessions, connection history and RDP configuration.

.DESCRIPTION
    Shows who is connected over RDP right now, where they connected from, and recent
    connection history from the TerminalServices operational log. Also reports the host's
    RDP configuration, including whether Network Level Authentication is required.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER IncludeHistory
    Also read connection history from the event log.

.PARAMETER Days
    How far back to read history. Default 7.

.PARAMETER DisconnectedOnly
    Only report sessions in a disconnected state, which still consume resources.

.EXAMPLE
    .\Get-RdpSessionReport.ps1 -ComputerName TS01 -IncludeHistory

.EXAMPLE
    .\Get-RdpSessionReport.ps1 -DisconnectedOnly

.NOTES
    Part of the PowerShell Tool Box. Requires administrative access to remote targets.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$IncludeHistory,
    [ValidateRange(1, 365)][int]$Days = 7,
    [switch]$DisconnectedOnly
)

process {
    foreach ($computer in $ComputerName) {
        $isLocal = ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost')

        # --- Configuration ---------------------------------------------------
        $config = {
            $tsKey  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
            $rdpKey = "$tsKey\WinStations\RDP-Tcp"

            $denied = (Get-ItemProperty -Path $tsKey -Name fDenyTSConnections -ErrorAction SilentlyContinue).fDenyTSConnections
            $nla    = (Get-ItemProperty -Path $rdpKey -Name UserAuthentication -ErrorAction SilentlyContinue).UserAuthentication
            $port   = (Get-ItemProperty -Path $rdpKey -Name PortNumber -ErrorAction SilentlyContinue).PortNumber
            $layer  = (Get-ItemProperty -Path $rdpKey -Name SecurityLayer -ErrorAction SilentlyContinue).SecurityLayer

            [pscustomobject]@{
                RdpEnabled    = ($denied -eq 0)
                NlaRequired   = ($nla -eq 1)
                Port          = if ($port) { $port } else { 3389 }
                SecurityLayer = switch ($layer) { 0 { 'RDP (weakest)' } 1 { 'Negotiate' } 2 { 'TLS (strongest)' } default { 'Unknown' } }
            }
        }

        $rdpConfig = try {
            if ($isLocal) { & $config } else { Invoke-Command -ComputerName $computer -ScriptBlock $config -ErrorAction Stop }
        }
        catch {
            Write-Warning "[$computer] Could not read the RDP configuration: $($_.Exception.Message)"
            $null
        }

        if ($rdpConfig) {
            [pscustomobject]@{
                ComputerName = $computer
                RecordType   = 'Configuration'
                UserName     = $null
                SessionId    = $null
                State        = $null
                SourceIp     = $null
                LogonTime    = $null
                IdleMinutes  = $null
                RdpEnabled   = $rdpConfig.RdpEnabled
                NlaRequired  = $rdpConfig.NlaRequired
                Port         = $rdpConfig.Port
                Note         = if (-not $rdpConfig.RdpEnabled) { 'RDP is disabled on this host' }
                               elseif (-not $rdpConfig.NlaRequired) { 'NLA is NOT required - enable it' }
                               elseif ($rdpConfig.Port -ne 3389) { "Listening on non-standard port $($rdpConfig.Port)" }
                               else { "Security layer: $($rdpConfig.SecurityLayer)" }
            }
        }

        # --- Current sessions --------------------------------------------------
        try {
            $quserOutput = if ($isLocal) { & quser.exe 2>&1 } else { & quser.exe /server:$computer 2>&1 }

            if ($quserOutput -notmatch 'No User exists') {
                foreach ($line in ($quserOutput | Select-Object -Skip 1)) {
                    if ([string]::IsNullOrWhiteSpace($line)) { continue }

                    $clean = $line -replace '^\s*>', ' '
                    $parts = $clean -split '\s{2,}' | Where-Object { $_ }
                    if ($parts.Count -lt 3) { continue }

                    if ($parts.Count -ge 6) {
                        $user = $parts[0].Trim(); $sessionName = $parts[1].Trim(); $sessionId = $parts[2].Trim()
                        $state = $parts[3].Trim(); $idle = $parts[4].Trim(); $logon = $parts[5].Trim()
                    }
                    else {
                        $user = $parts[0].Trim(); $sessionName = $null; $sessionId = $parts[1].Trim()
                        $state = $parts[2].Trim()
                        $idle = if ($parts.Count -gt 3) { $parts[3].Trim() } else { $null }
                        $logon = if ($parts.Count -gt 4) { $parts[4].Trim() } else { $null }
                    }

                    # Only RDP and disconnected sessions are relevant here.
                    $isRdp = ($sessionName -like 'rdp*') -or (-not $sessionName)
                    if (-not $isRdp) { continue }
                    if ($DisconnectedOnly -and $state -ne 'Disc') { continue }

                    $idleMinutes = switch -Regex ($idle) {
                        '^\.$|^none$'          { 0 }
                        '^\d+$'                { [int]$idle }
                        '^(\d+):(\d+)$'        { ([int]$Matches[1] * 60) + [int]$Matches[2] }
                        '^(\d+)\+(\d+):(\d+)$' { ([int]$Matches[1] * 1440) + ([int]$Matches[2] * 60) + [int]$Matches[3] }
                        default                { $null }
                    }

                    $parsedLogon = try { [datetime]$logon } catch { $logon }

                    [pscustomobject]@{
                        ComputerName = $computer
                        RecordType   = 'ActiveSession'
                        UserName     = $user
                        SessionId    = $sessionId
                        State        = if ($state -eq 'Disc') { 'Disconnected' } else { $state }
                        SourceIp     = $null
                        LogonTime    = $parsedLogon
                        IdleMinutes  = $idleMinutes
                        RdpEnabled   = $rdpConfig.RdpEnabled
                        NlaRequired  = $rdpConfig.NlaRequired
                        Port         = $rdpConfig.Port
                        Note         = if ($state -eq 'Disc' -and $idleMinutes -gt 480) {
                                           'Disconnected for over 8 hours - consider logging it off'
                                       } else { $null }
                    }
                }
            }
        }
        catch {
            Write-Verbose "[$computer] quser unavailable: $($_.Exception.Message)"
        }

        # --- History ------------------------------------------------------------
        if ($IncludeHistory) {
            $winEventArgs = @{
                FilterHashtable = @{
                    LogName   = 'Microsoft-Windows-TerminalServices-LocalSessionManager/Operational'
                    Id        = 21, 23, 24, 25
                    StartTime = (Get-Date).AddDays(-$Days)
                }
                ErrorAction = 'Stop'
            }
            if (-not $isLocal) { $winEventArgs.ComputerName = $computer }

            try {
                foreach ($logEvent in (Get-WinEvent @winEventArgs)) {
                    $xml = [xml]$logEvent.ToXml()
                    $user = $xml.Event.UserData.EventXML.User
                    $address = $xml.Event.UserData.EventXML.Address

                    $eventType = switch ($logEvent.Id) {
                        21 { 'Logon' } 23 { 'Logoff' } 24 { 'Disconnected' } 25 { 'Reconnected' }
                    }

                    [pscustomobject]@{
                        ComputerName = $computer
                        RecordType   = "History: $eventType"
                        UserName     = $user
                        SessionId    = $xml.Event.UserData.EventXML.SessionID
                        State        = $eventType
                        SourceIp     = $address
                        LogonTime    = $logEvent.TimeCreated
                        IdleMinutes  = $null
                        RdpEnabled   = $rdpConfig.RdpEnabled
                        NlaRequired  = $rdpConfig.NlaRequired
                        Port         = $rdpConfig.Port
                        Note         = $null
                    }
                }
            }
            catch {
                if ($_.Exception.Message -notmatch 'No events were found') {
                    Write-Warning "[$computer] Could not read the RDP history log: $($_.Exception.Message)"
                }
            }
        }
    }
}
