<#
.SYNOPSIS
    Inventories installed device drivers and highlights old or problem devices.

.DESCRIPTION
    Combines signed driver data with Plug and Play device status so you can spot drivers
    that are unsigned, years out of date, or attached to a device reporting an error code.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER OlderThanYears
    Flag drivers with a driver date older than this many years. Default 3.

.PARAMETER ProblemsOnly
    Return only devices with a non-zero PnP error code or an unsigned driver.

.EXAMPLE
    .\Get-DriverInventory.ps1 -ProblemsOnly

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [int]$OlderThanYears = 3,
    [switch]$ProblemsOnly
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{ ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            $problemDevices = @{}
            Get-CimInstance -ClassName Win32_PnPEntity @cimArgs |
                Where-Object { $_.ConfigManagerErrorCode -ne 0 } |
                ForEach-Object { $problemDevices[$_.DeviceID] = $_.ConfigManagerErrorCode }

            $cutoff = (Get-Date).AddYears(-$OlderThanYears)

            Get-CimInstance -ClassName Win32_PnPSignedDriver @cimArgs |
                Where-Object { $_.DeviceName } |
                ForEach-Object {
                    $errorCode = $problemDevices[$_.DeviceID]
                    $isOld     = $_.DriverDate -and $_.DriverDate -lt $cutoff

                    $obj = [pscustomobject]@{
                        ComputerName  = $computer
                        DeviceName    = $_.DeviceName
                        Manufacturer  = $_.Manufacturer
                        DriverVersion = $_.DriverVersion
                        DriverDate    = $_.DriverDate
                        DriverAgeDays = if ($_.DriverDate) { [math]::Round(((Get-Date) - $_.DriverDate).TotalDays, 0) } else { $null }
                        IsSigned      = [bool]$_.IsSigned
                        DeviceClass   = $_.DeviceClass
                        ProblemCode   = $errorCode
                        Outdated      = [bool]$isOld
                    }

                    if ($ProblemsOnly) {
                        if ($errorCode -or -not $obj.IsSigned) { $obj }
                    } else {
                        $obj
                    }
                }
        }
        catch {
            Write-Warning "[$computer] Driver inventory failed: $($_.Exception.Message)"
        }
    }
}
