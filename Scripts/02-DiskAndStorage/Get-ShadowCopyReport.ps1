<#
.SYNOPSIS
    Reports Volume Shadow Copy snapshots and the storage they consume.

.DESCRIPTION
    Lists existing shadow copies per volume along with the configured storage limits, so you
    can tell whether Previous Versions actually has room to keep useful restore points.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.EXAMPLE
    .\Get-ShadowCopyReport.ps1

.EXAMPLE
    .\Get-ShadowCopyReport.ps1 -ComputerName FILESRV01 | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Requires elevation.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{ ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            $copies   = Get-CimInstance -ClassName Win32_ShadowCopy @cimArgs
            $storage  = Get-CimInstance -ClassName Win32_ShadowStorage @cimArgs
            $volumes  = Get-CimInstance -ClassName Win32_Volume @cimArgs

            if (-not $copies -and -not $storage) {
                Write-Warning "[$computer] No shadow copies or shadow storage configured."
                continue
            }

            foreach ($store in $storage) {
                $volume = $volumes | Where-Object { $_.DeviceID -eq $store.Volume.DeviceID }
                $volumeCopies = $copies | Where-Object { $_.VolumeName -eq $store.Volume.DeviceID }

                [pscustomobject]@{
                    ComputerName   = $computer
                    Volume         = $volume.DriveLetter
                    VolumeLabel    = $volume.Label
                    SnapshotCount  = @($volumeCopies).Count
                    OldestSnapshot = ($volumeCopies | Sort-Object InstallDate | Select-Object -First 1).InstallDate
                    NewestSnapshot = ($volumeCopies | Sort-Object InstallDate | Select-Object -Last 1).InstallDate
                    UsedSpaceGB    = [math]::Round($store.UsedSpace / 1GB, 2)
                    AllocatedGB    = [math]::Round($store.AllocatedSpace / 1GB, 2)
                    MaxSpaceGB     = if ($store.MaxSpace -ge [uint64]::MaxValue) { 'Unbounded' }
                                     else { [math]::Round($store.MaxSpace / 1GB, 2) }
                    PercentOfMax   = if ($store.MaxSpace -and $store.MaxSpace -lt [uint64]::MaxValue) {
                                         [math]::Round(($store.UsedSpace / $store.MaxSpace) * 100, 1)
                                     } else { $null }
                }
            }
        }
        catch {
            Write-Warning "[$computer] Shadow copy query failed: $($_.Exception.Message)"
        }
    }
}
