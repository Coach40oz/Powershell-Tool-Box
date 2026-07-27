<#
.SYNOPSIS
    Reports how long each computer has been running since its last boot.

.DESCRIPTION
    Returns last boot time, uptime as a timespan, and a flag for machines that have
    exceeded a reboot threshold. Handy for patch compliance and "have you rebooted?" checks.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER WarnAfterDays
    Uptime in days above which a machine is flagged as needing a reboot. Default 30.

.EXAMPLE
    .\Get-SystemUptime.ps1 -ComputerName (Get-Content .\servers.txt) -WarnAfterDays 14 |
        Where-Object NeedsReboot

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [int]$WarnAfterDays = 30
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $params = @{ ClassName = 'Win32_OperatingSystem'; ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $params.ComputerName = $computer
            }

            $os     = Get-CimInstance @params
            $uptime = (Get-Date) - $os.LastBootUpTime

            [pscustomobject]@{
                ComputerName = $computer
                LastBootTime = $os.LastBootUpTime
                UptimeDays   = [math]::Round($uptime.TotalDays, 2)
                Uptime       = '{0}d {1}h {2}m' -f $uptime.Days, $uptime.Hours, $uptime.Minutes
                NeedsReboot  = $uptime.TotalDays -gt $WarnAfterDays
                Online       = $true
            }
        }
        catch {
            Write-Warning "[$computer] Unreachable: $($_.Exception.Message)"
            [pscustomobject]@{
                ComputerName = $computer
                LastBootTime = $null
                UptimeDays   = $null
                Uptime       = $null
                NeedsReboot  = $null
                Online       = $false
            }
        }
    }
}
