<#
.SYNOPSIS
    Reports the USB storage devices that have been connected to a machine.

.DESCRIPTION
    Reads the USBSTOR registry keys and, where available, the DriverFrameworks event log to
    build a history of removable storage: vendor, product, serial number and first/last
    connection. Standard practice for data-handling investigations and asset audits.

.PARAMETER ComputerName
    Computer to inspect. Defaults to the local machine.

.PARAMETER Since
    Only report devices whose last connection is after this date.

.PARAMETER IncludeCurrentlyConnected
    Also flag which devices are attached right now.

.EXAMPLE
    .\Get-UsbDeviceHistory.ps1

.EXAMPLE
    .\Get-UsbDeviceHistory.ps1 -Since (Get-Date).AddDays(-30) | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. Registry history persists after a
    device is removed, so an entry does not mean the device is still present. Use this on
    machines you are authorised to examine.
#>
[CmdletBinding()]
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [datetime]$Since,
    [switch]$IncludeCurrentlyConnected
)

$collect = {
    param($SinceDate)

    $results = [System.Collections.Generic.List[object]]::new()

    # --- USBSTOR: the device class history ---
    $usbStorPath = 'HKLM:\SYSTEM\CurrentControlSet\Enum\USBSTOR'
    if (Test-Path -Path $usbStorPath) {
        foreach ($deviceKey in (Get-ChildItem -Path $usbStorPath -ErrorAction SilentlyContinue)) {
            # Key name looks like: Disk&Ven_SanDisk&Prod_Cruzer&Rev_1.00
            $parts = $deviceKey.PSChildName -split '&'
            $vendor  = ($parts | Where-Object { $_ -like 'Ven_*' })  -replace '^Ven_', ''
            $product = ($parts | Where-Object { $_ -like 'Prod_*' }) -replace '^Prod_', ''
            $revision= ($parts | Where-Object { $_ -like 'Rev_*' })  -replace '^Rev_', ''

            foreach ($instanceKey in (Get-ChildItem -Path $deviceKey.PSPath -ErrorAction SilentlyContinue)) {
                $props = Get-ItemProperty -Path $instanceKey.PSPath -ErrorAction SilentlyContinue

                # Timestamps live under the Properties subkey on modern Windows.
                $firstInstall = $null
                $lastArrival  = $null
                $lastRemoval  = $null

                $propsKey = Join-Path $instanceKey.PSPath 'Properties\{83da6326-97a6-4088-9453-a1923f573b29}'
                foreach ($map in @{ '0064' = 'First'; '0066' = 'Arrival'; '0067' = 'Removal' }.GetEnumerator()) {
                    $valuePath = Join-Path $propsKey $map.Key
                    if (Test-Path -Path $valuePath) {
                        $raw = (Get-ItemProperty -Path $valuePath -Name '(default)' -ErrorAction SilentlyContinue).'(default)'
                        if ($raw -is [byte[]] -and $raw.Length -ge 8) {
                            try {
                                $fileTime = [BitConverter]::ToInt64($raw, 0)
                                $value = [datetime]::FromFileTime($fileTime)
                                switch ($map.Value) {
                                    'First'   { $firstInstall = $value }
                                    'Arrival' { $lastArrival  = $value }
                                    'Removal' { $lastRemoval  = $value }
                                }
                            }
                            catch { }
                        }
                    }
                }

                # Fall back to the key's own write time if the properties are absent.
                if (-not $firstInstall) {
                    $firstInstall = try {
                        [datetime]::FromFileTime((Get-Item -Path $instanceKey.PSPath).LastWriteTime.ToFileTime())
                    } catch { $null }
                }

                $lastSeen = @($lastArrival, $lastRemoval, $firstInstall) |
                    Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1

                if ($SinceDate -and $lastSeen -and $lastSeen -lt $SinceDate) { continue }

                $results.Add([pscustomobject]@{
                    ComputerName  = $env:COMPUTERNAME
                    Vendor        = $vendor
                    Product       = $product
                    Revision      = $revision
                    SerialNumber  = $instanceKey.PSChildName
                    FriendlyName  = $props.FriendlyName
                    DeviceDesc    = $props.DeviceDesc
                    FirstConnected= $firstInstall
                    LastConnected = $lastArrival
                    LastRemoved   = $lastRemoval
                    LastSeen      = $lastSeen
                    Source        = 'USBSTOR registry'
                })
            }
        }
    }

    $results
}

try {
    $history = if ($ComputerName -eq $env:COMPUTERNAME -or $ComputerName -eq 'localhost') {
        & $collect $Since
    }
    else {
        Invoke-Command -ComputerName $ComputerName -ScriptBlock $collect -ArgumentList $Since -ErrorAction Stop
    }
}
catch {
    throw "[$ComputerName] USB history collection failed: $($_.Exception.Message)"
}

# --- Currently attached devices ------------------------------------------------
$connectedSerials = @()
if ($IncludeCurrentlyConnected) {
    try {
        $cimArgs = @{ ClassName = 'Win32_DiskDrive'; Filter = "InterfaceType='USB'"; ErrorAction = 'Stop' }
        if ($ComputerName -ne $env:COMPUTERNAME -and $ComputerName -ne 'localhost') {
            $cimArgs.ComputerName = $ComputerName
        }
        $connectedSerials = (Get-CimInstance @cimArgs).PNPDeviceID
    }
    catch { Write-Verbose "Could not enumerate attached USB disks: $($_.Exception.Message)" }
}

$history | ForEach-Object {
    $device = $_
    $isConnected = [bool]($connectedSerials | Where-Object { $_ -like "*$($device.SerialNumber)*" })
    $device | Add-Member -NotePropertyName CurrentlyConnected -NotePropertyValue $isConnected -PassThru
} | Sort-Object LastSeen -Descending
