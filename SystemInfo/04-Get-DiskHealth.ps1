<#
.SYNOPSIS
    Reports disk space usage with color-coded warnings.
.DESCRIPTION
    Checks all fixed drives and flags those below free-space thresholds.
.PARAMETER WarningThresholdPercent
    Percentage of free space below which a warning is shown. Default 20.
.PARAMETER CriticalThresholdPercent
    Percentage of free space below which a critical alert is shown. Default 10.
.EXAMPLE
    .\04-Get-DiskHealth.ps1
#>

param(
    [int]$WarningThresholdPercent = 20,
    [int]$CriticalThresholdPercent = 10
)

$disks = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType=3"

foreach ($disk in $disks) {
    $freePercent = [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 1)
    $status = if ($freePercent -le $CriticalThresholdPercent) { "CRITICAL" }
              elseif ($freePercent -le $WarningThresholdPercent) { "WARNING" }
              else { "OK" }

    [PSCustomObject]@{
        Drive       = $disk.DeviceID
        Size_GB     = [math]::Round($disk.Size / 1GB, 2)
        Free_GB     = [math]::Round($disk.FreeSpace / 1GB, 2)
        FreePercent = $freePercent
        Status      = $status
    }
}
