<#
.SYNOPSIS
    Shows who is currently signed in to one or more computers, and how.

.DESCRIPTION
    Distinguishes console sessions from RDP sessions and disconnected sessions still holding
    resources. Essential before rebooting a server, and for finding the person who left a
    session open on a shared machine three weeks ago.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER ActiveOnly
    Only report active sessions, excluding disconnected ones.

.PARAMETER IdleLongerThanMinutes
    Only report sessions idle for longer than this.

.EXAMPLE
    .\Get-LoggedOnUsers.ps1 -ComputerName (Get-Content .\servers.txt)

.EXAMPLE
    .\Get-LoggedOnUsers.ps1 -IdleLongerThanMinutes 240 | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Requires administrative access to remote targets.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$ActiveOnly,
    [int]$IdleLongerThanMinutes
)

process {
    foreach ($computer in $ComputerName) {

        # quser gives session state and idle time, which WMI does not.
        $sessions = @()
        try {
            $quserOutput = if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
                & quser.exe 2>&1
            }
            else {
                & quser.exe /server:$computer 2>&1
            }

            if ($quserOutput -match 'No User exists') {
                Write-Verbose "[$computer] No sessions."
                continue
            }

            # Skip the header row, then parse fixed-ish columns.
            foreach ($line in ($quserOutput | Select-Object -Skip 1)) {
                if ([string]::IsNullOrWhiteSpace($line)) { continue }

                # A leading '>' marks the session running quser itself.
                $clean = $line -replace '^\s*>', ' '
                $parts = $clean -split '\s{2,}' | Where-Object { $_ }

                if ($parts.Count -lt 3) { continue }

                # Disconnected sessions have no session name, shifting the columns.
                if ($parts.Count -ge 6) {
                    $userName    = $parts[0].Trim()
                    $sessionName = $parts[1].Trim()
                    $sessionId   = $parts[2].Trim()
                    $state       = $parts[3].Trim()
                    $idleTime    = $parts[4].Trim()
                    $logonTime   = $parts[5].Trim()
                }
                else {
                    $userName    = $parts[0].Trim()
                    $sessionName = $null
                    $sessionId   = $parts[1].Trim()
                    $state       = $parts[2].Trim()
                    $idleTime    = if ($parts.Count -gt 3) { $parts[3].Trim() } else { $null }
                    $logonTime   = if ($parts.Count -gt 4) { $parts[4].Trim() } else { $null }
                }

                # Idle time is '.', 'none', 'mm' or 'hh:mm' or 'd+hh:mm'.
                $idleMinutes = switch -Regex ($idleTime) {
                    '^\.$|^none$' { 0 }
                    '^\d+$'       { [int]$idleTime }
                    '^(\d+):(\d+)$' { ([int]$Matches[1] * 60) + [int]$Matches[2] }
                    '^(\d+)\+(\d+):(\d+)$' { ([int]$Matches[1] * 1440) + ([int]$Matches[2] * 60) + [int]$Matches[3] }
                    default { $null }
                }

                $parsedLogon = try { [datetime]$logonTime } catch { $logonTime }

                $sessions += [pscustomobject]@{
                    ComputerName = $computer
                    UserName     = $userName
                    SessionName  = $sessionName
                    SessionId    = $sessionId
                    State        = $state
                    IdleMinutes  = $idleMinutes
                    IdleHours    = if ($null -ne $idleMinutes) { [math]::Round($idleMinutes / 60, 1) } else { $null }
                    LogonTime    = $parsedLogon
                    SessionType  = if ($sessionName -like 'rdp*') { 'RDP' }
                                   elseif ($sessionName -eq 'console') { 'Console' }
                                   elseif (-not $sessionName) { 'Disconnected' }
                                   else { $sessionName }
                    Source       = 'quser'
                }
            }
        }
        catch {
            Write-Verbose "[$computer] quser failed: $($_.Exception.Message). Falling back to CIM."
        }

        # Fall back to WMI where quser is unavailable (Core installs, restricted hosts).
        if (-not $sessions) {
            try {
                $cimArgs = @{ ClassName = 'Win32_LogonSession'; ErrorAction = 'Stop' }
                if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                    $cimArgs.ComputerName = $computer
                }

                $logonSessions = Get-CimInstance @cimArgs | Where-Object { $_.LogonType -in 2, 10, 11 }

                foreach ($session in $logonSessions) {
                    $account = Get-CimAssociatedInstance -InputObject $session `
                        -Association Win32_LoggedOnUser -ErrorAction SilentlyContinue | Select-Object -First 1

                    if (-not $account) { continue }

                    $sessions += [pscustomobject]@{
                        ComputerName = $computer
                        UserName     = "$($account.Domain)\$($account.Name)"
                        SessionName  = $null
                        SessionId    = $session.LogonId
                        State        = 'Active'
                        IdleMinutes  = $null
                        IdleHours    = $null
                        LogonTime    = $session.StartTime
                        SessionType  = switch ($session.LogonType) {
                            2  { 'Console' } 10 { 'RDP' } 11 { 'Cached' } default { "Type $($session.LogonType)" }
                        }
                        Source       = 'CIM'
                    }
                }
            }
            catch {
                Write-Warning "[$computer] Could not enumerate sessions: $($_.Exception.Message)"
                continue
            }
        }

        $output = $sessions | Sort-Object UserName -Unique
        if ($ActiveOnly)            { $output = $output | Where-Object State -eq 'Active' }
        if ($IdleLongerThanMinutes) { $output = $output | Where-Object { $_.IdleMinutes -gt $IdleLongerThanMinutes } }

        $output
    }
}
