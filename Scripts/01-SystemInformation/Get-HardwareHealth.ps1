<#
.SYNOPSIS
    Summarises hardware health indicators: battery, memory pressure, disk status and thermals.

.DESCRIPTION
    Pulls together the quick checks a technician runs before blaming software: battery wear,
    physical disk health from the Storage subsystem, available memory, and thermal zone
    temperature where the firmware exposes it.

.PARAMETER ComputerName
    Computer to query. Defaults to the local machine.

.EXAMPLE
    .\Get-HardwareHealth.ps1

.NOTES
    Part of the PowerShell Tool Box. Thermal data is not exposed by all vendors.
#>
[CmdletBinding()]
param(
    [string]$ComputerName = $env:COMPUTERNAME
)

$cimArgs = @{ ErrorAction = 'SilentlyContinue' }
if ($ComputerName -ne $env:COMPUTERNAME -and $ComputerName -ne 'localhost') {
    $cimArgs.ComputerName = $ComputerName
}

# --- Battery -----------------------------------------------------------------
$battery = Get-CimInstance -ClassName Win32_Battery @cimArgs | Select-Object -First 1
$batteryInfo = if ($battery) {
    $full    = Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity @cimArgs | Select-Object -First 1
    $design  = Get-CimInstance -Namespace root\wmi -ClassName BatteryStaticData @cimArgs | Select-Object -First 1
    $health  = if ($full -and $design -and $design.DesignedCapacity -gt 0) {
        [math]::Round(($full.FullChargedCapacity / $design.DesignedCapacity) * 100, 1)
    } else { $null }

    [pscustomobject]@{
        Present        = $true
        ChargePercent  = $battery.EstimatedChargeRemaining
        Status         = switch ($battery.BatteryStatus) {
            1 { 'Discharging' } 2 { 'On AC' } 3 { 'Fully Charged' }
            4 { 'Low' } 5 { 'Critical' } default { "Code $($battery.BatteryStatus)" }
        }
        HealthPercent  = $health
    }
} else {
    [pscustomobject]@{ Present = $false; ChargePercent = $null; Status = 'No battery'; HealthPercent = $null }
}

# --- Memory ------------------------------------------------------------------
$os = Get-CimInstance -ClassName Win32_OperatingSystem @cimArgs
$memUsedPercent = if ($os) {
    [math]::Round((($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / $os.TotalVisibleMemorySize) * 100, 1)
} else { $null }

# --- Physical disks ----------------------------------------------------------
$diskHealth = try {
    Get-PhysicalDisk -CimSession $(if ($cimArgs.ComputerName) { $cimArgs.ComputerName } else { $env:COMPUTERNAME }) -ErrorAction Stop |
        ForEach-Object { '{0}: {1}/{2}' -f $_.FriendlyName, $_.HealthStatus, $_.OperationalStatus }
} catch { @('Storage module unavailable') }

# --- Thermal -----------------------------------------------------------------
$tempC = Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature @cimArgs |
    ForEach-Object { [math]::Round(($_.CurrentTemperature / 10) - 273.15, 1) }

[pscustomobject]@{
    ComputerName      = $ComputerName
    BatteryPresent    = $batteryInfo.Present
    BatteryCharge     = $batteryInfo.ChargePercent
    BatteryStatus     = $batteryInfo.Status
    BatteryHealthPct  = $batteryInfo.HealthPercent
    MemoryUsedPercent = $memUsedPercent
    MemoryFreeGB      = if ($os) { [math]::Round($os.FreePhysicalMemory / 1MB, 2) } else { $null }
    PhysicalDisks     = $diskHealth -join '; '
    TemperatureC      = if ($tempC) { ($tempC | Measure-Object -Maximum).Maximum } else { 'Not exposed' }
    CheckedOn         = Get-Date
}
