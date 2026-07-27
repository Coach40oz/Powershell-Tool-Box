<#
.SYNOPSIS
    Reports full IP configuration for every network adapter.

.DESCRIPTION
    One view of what ipconfig /all shows plus link speed, driver version and DHCP lease
    details, returned as objects you can filter and export.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER ConnectedOnly
    Only return adapters that are up.

.EXAMPLE
    .\Get-NetworkAdapterInfo.ps1 -ConnectedOnly | Format-List

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$ConnectedOnly
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{ ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            $adapters = Get-CimInstance -ClassName Win32_NetworkAdapter -Filter 'PhysicalAdapter=True' @cimArgs
            $configs  = Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration @cimArgs

            foreach ($adapter in $adapters) {
                if ($ConnectedOnly -and $adapter.NetConnectionStatus -ne 2) { continue }

                $cfg = $configs | Where-Object Index -eq $adapter.Index

                [pscustomobject]@{
                    ComputerName   = $computer
                    Name           = $adapter.NetConnectionID
                    Description    = $adapter.Name
                    Status         = switch ($adapter.NetConnectionStatus) {
                        0 { 'Disconnected' } 1 { 'Connecting' } 2 { 'Connected' }
                        3 { 'Disconnecting' } 4 { 'Hardware Not Present' }
                        5 { 'Hardware Disabled' } 6 { 'Hardware Malfunction' }
                        7 { 'Media Disconnected' } default { 'Unknown' }
                    }
                    MacAddress     = $adapter.MACAddress
                    SpeedMbps      = if ($adapter.Speed) { [math]::Round($adapter.Speed / 1MB, 0) } else { $null }
                    IPAddress      = ($cfg.IPAddress      -join ', ')
                    SubnetMask     = ($cfg.IPSubnet       -join ', ')
                    Gateway        = ($cfg.DefaultIPGateway -join ', ')
                    DnsServers     = ($cfg.DNSServerSearchOrder -join ', ')
                    DhcpEnabled    = $cfg.DHCPEnabled
                    DhcpServer     = $cfg.DHCPServer
                    LeaseObtained  = $cfg.DHCPLeaseObtained
                    LeaseExpires   = $cfg.DHCPLeaseExpires
                    DnsDomain      = $cfg.DNSDomain
                    WinsPrimary    = $cfg.WINSPrimaryServer
                    Manufacturer   = $adapter.Manufacturer
                }
            }
        }
        catch {
            Write-Warning "[$computer] Adapter query failed: $($_.Exception.Message)"
        }
    }
}
