<#
.SYNOPSIS
    Shows system uptime and last boot time.
.DESCRIPTION
    Retrieves the last boot time and calculates total uptime for one or more computers.
.PARAMETER ComputerName
    One or more computer names to check. Defaults to the local machine.
.EXAMPLE
    .\03-Get-UptimeReport.ps1
    .\03-Get-UptimeReport.ps1 -ComputerName Server01, Server02
#>

param(
    [string[]]$ComputerName = $env:COMPUTERNAME
)

foreach ($computer in $ComputerName) {
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ComputerName $computer -ErrorAction Stop
        $uptime = (Get-Date) - $os.LastBootUpTime

        [PSCustomObject]@{
            Computer     = $computer
            LastBoot     = $os.LastBootUpTime
            UptimeDays   = $uptime.Days
            UptimeHours  = $uptime.Hours
            UptimeMinutes = $uptime.Minutes
        }
    }
    catch {
        Write-Warning "Failed to query ${computer}: $_"
    }
}
