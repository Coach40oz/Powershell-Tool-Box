<#
.SYNOPSIS
    Lists all network adapters with IP configuration details.
.DESCRIPTION
    Provides a clean summary of each active network adapter including IP, gateway, and DNS.
.EXAMPLE
    .\08-Get-NetworkAdapterReport.ps1
#>

$adapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' }

foreach ($adapter in $adapters) {
    $ipConfig = Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue |
        Where-Object { $_.AddressFamily -eq 'IPv4' }
    $gateway = Get-NetRoute -InterfaceIndex $adapter.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue
    $dns = Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue

    [PSCustomObject]@{
        Name        = $adapter.Name
        Description = $adapter.InterfaceDescription
        MAC         = $adapter.MacAddress
        Speed_Mbps  = $adapter.LinkSpeed
        IPv4        = $ipConfig.IPAddress -join ', '
        Gateway     = $gateway.NextHop -join ', '
        DNS         = ($dns.ServerAddresses) -join ', '
    }
}
