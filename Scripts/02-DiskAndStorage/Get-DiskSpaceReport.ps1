<#
.SYNOPSIS
    Reports free space on fixed drives and flags volumes below a threshold.

.DESCRIPTION
    Returns one object per fixed volume with size, free space, percentage free and a
    severity rating. Designed to be piped straight into a CSV, an email or a monitor.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER WarningPercent
    Percent free at or below which a drive is marked Warning. Default 15.

.PARAMETER CriticalPercent
    Percent free at or below which a drive is marked Critical. Default 5.

.PARAMETER LowSpaceOnly
    Return only drives in a Warning or Critical state.

.EXAMPLE
    .\Get-DiskSpaceReport.ps1 -ComputerName SRV01,SRV02 -LowSpaceOnly

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [ValidateRange(1, 99)][int]$WarningPercent = 15,
    [ValidateRange(1, 99)][int]$CriticalPercent = 5,
    [switch]$LowSpaceOnly
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{
                ClassName   = 'Win32_LogicalDisk'
                Filter      = 'DriveType=3'
                ErrorAction = 'Stop'
            }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            foreach ($disk in Get-CimInstance @cimArgs) {
                if (-not $disk.Size) { continue }

                $percentFree = [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 2)
                $status = if     ($percentFree -le $CriticalPercent) { 'Critical' }
                          elseif ($percentFree -le $WarningPercent)  { 'Warning'  }
                          else                                      { 'OK'       }

                if ($LowSpaceOnly -and $status -eq 'OK') { continue }

                [pscustomobject]@{
                    ComputerName = $computer
                    Drive        = $disk.DeviceID
                    Label        = $disk.VolumeName
                    FileSystem   = $disk.FileSystem
                    TotalGB      = [math]::Round($disk.Size / 1GB, 2)
                    UsedGB       = [math]::Round(($disk.Size - $disk.FreeSpace) / 1GB, 2)
                    FreeGB       = [math]::Round($disk.FreeSpace / 1GB, 2)
                    PercentFree  = $percentFree
                    Status       = $status
                    CheckedOn    = Get-Date
                }
            }
        }
        catch {
            Write-Warning "[$computer] Disk query failed: $($_.Exception.Message)"
        }
    }
}
