<#
.SYNOPSIS
    Reports physical disk health, wear level and SMART reliability counters.

.DESCRIPTION
    Combines Get-PhysicalDisk with the storage reliability counters to surface read/write
    errors, temperature, power-on hours and SSD wear. Flags any disk that is not Healthy so
    you can replace it before it fails.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER UnhealthyOnly
    Return only disks that are not reporting Healthy/OK.

.EXAMPLE
    .\Get-DiskHealth.ps1

.EXAMPLE
    .\Get-DiskHealth.ps1 -ComputerName SRV01,SRV02 -UnhealthyOnly

.NOTES
    Part of the PowerShell Tool Box. Requires the Storage module (Windows 8/2012 and later).
    Not every controller exposes reliability counters; those fields will be blank.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$UnhealthyOnly
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $session = $null
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $session = New-CimSession -ComputerName $computer -ErrorAction Stop
            }

            $diskArgs = @{ ErrorAction = 'Stop' }
            if ($session) { $diskArgs.CimSession = $session }

            foreach ($disk in Get-PhysicalDisk @diskArgs) {
                $rel = try { $disk | Get-StorageReliabilityCounter -ErrorAction Stop } catch { $null }

                $obj = [pscustomobject]@{
                    ComputerName      = $computer
                    FriendlyName      = $disk.FriendlyName
                    SerialNumber      = $disk.SerialNumber
                    MediaType         = $disk.MediaType
                    BusType           = $disk.BusType
                    SizeGB            = [math]::Round($disk.Size / 1GB, 2)
                    HealthStatus      = $disk.HealthStatus
                    OperationalStatus = $disk.OperationalStatus
                    WearPercent       = $rel.Wear
                    TemperatureC      = $rel.Temperature
                    PowerOnHours      = $rel.PowerOnHours
                    ReadErrorsTotal   = $rel.ReadErrorsTotal
                    WriteErrorsTotal  = $rel.WriteErrorsTotal
                    NeedsAttention    = ($disk.HealthStatus -ne 'Healthy' -or
                                         ($rel.Wear -gt 80) -or
                                         ($rel.ReadErrorsTotal -gt 0) -or
                                         ($rel.WriteErrorsTotal -gt 0))
                }

                if ($UnhealthyOnly -and -not $obj.NeedsAttention) { continue }
                $obj
            }

            if ($session) { Remove-CimSession -CimSession $session -ErrorAction SilentlyContinue }
        }
        catch {
            Write-Warning "[$computer] Disk health query failed: $($_.Exception.Message)"
        }
    }
}
