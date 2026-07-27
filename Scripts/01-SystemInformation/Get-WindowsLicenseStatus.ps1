<#
.SYNOPSIS
    Reports Windows activation and licensing status.

.DESCRIPTION
    Queries SoftwareLicensingProduct for the active Windows SKU and translates the numeric
    licence status into plain English, including grace period days remaining and the
    partial product key. Useful for auditing activation across a fleet.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER UnlicensedOnly
    Return only machines that are not fully licensed.

.EXAMPLE
    .\Get-WindowsLicenseStatus.ps1 -ComputerName (Get-Content .\pcs.txt) -UnlicensedOnly

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$UnlicensedOnly
)

begin {
    $statusMap = @{
        0 = 'Unlicensed'
        1 = 'Licensed'
        2 = 'Out-Of-Box Grace Period'
        3 = 'Out-Of-Tolerance Grace Period'
        4 = 'Non-Genuine Grace Period'
        5 = 'Notification'
        6 = 'Extended Grace'
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{
                ClassName   = 'SoftwareLicensingProduct'
                Filter      = "PartialProductKey IS NOT NULL AND Name LIKE 'Windows%'"
                ErrorAction = 'Stop'
            }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            $products = Get-CimInstance @cimArgs
            if (-not $products) {
                Write-Warning "[$computer] No licensed Windows product found."
                continue
            }

            foreach ($p in $products) {
                $obj = [pscustomobject]@{
                    ComputerName      = $computer
                    ProductName       = $p.Name
                    Description       = $p.Description
                    PartialProductKey = $p.PartialProductKey
                    LicenseStatus     = if ($statusMap.ContainsKey([int]$p.LicenseStatus)) {
                                            $statusMap[[int]$p.LicenseStatus]
                                        } else { "Unknown ($($p.LicenseStatus))" }
                    IsLicensed        = ($p.LicenseStatus -eq 1)
                    GraceDaysLeft     = [math]::Round($p.GracePeriodRemaining / 1440, 1)
                    KmsServer         = $p.KeyManagementServiceMachine
                    CheckedOn         = Get-Date
                }

                if ($UnlicensedOnly -and $obj.IsLicensed) { continue }
                $obj
            }
        }
        catch {
            Write-Warning "[$computer] Licence query failed: $($_.Exception.Message)"
        }
    }
}
