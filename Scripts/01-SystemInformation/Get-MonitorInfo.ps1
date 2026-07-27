<#
.SYNOPSIS
    Lists attached monitors with manufacturer, model, serial number and year of manufacture.

.DESCRIPTION
    Reads WmiMonitorID from the root\wmi namespace and decodes the byte arrays into readable
    strings. Monitor serial numbers are otherwise painful to collect for asset records.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.EXAMPLE
    .\Get-MonitorInfo.ps1 -ComputerName PC01 | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Some monitors report an empty serial number by design.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME
)

begin {
    function ConvertFrom-EdidArray {
        param([uint16[]]$Bytes)
        if (-not $Bytes) { return $null }
        (($Bytes | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ }) -join '').Trim()
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{
                Namespace   = 'root\wmi'
                ClassName   = 'WmiMonitorID'
                ErrorAction = 'Stop'
            }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            $monitors = Get-CimInstance @cimArgs
            if (-not $monitors) {
                Write-Warning "[$computer] No monitors reported."
                continue
            }

            $index = 0
            foreach ($m in $monitors) {
                $index++
                [pscustomobject]@{
                    ComputerName     = $computer
                    MonitorNumber    = $index
                    Manufacturer     = ConvertFrom-EdidArray $m.ManufacturerName
                    Model            = ConvertFrom-EdidArray $m.UserFriendlyName
                    ProductCode      = ConvertFrom-EdidArray $m.ProductCodeID
                    SerialNumber     = ConvertFrom-EdidArray $m.SerialNumberID
                    YearOfManufacture= $m.YearOfManufacture
                    WeekOfManufacture= $m.WeekOfManufacture
                    Active           = $m.Active
                }
            }
        }
        catch {
            Write-Warning "[$computer] Monitor query failed: $($_.Exception.Message)"
        }
    }
}
