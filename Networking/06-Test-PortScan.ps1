<#
.SYNOPSIS
    Tests connectivity to specified ports on a target host.
.DESCRIPTION
    Performs a TCP connection test against one or more ports to verify network accessibility.
.PARAMETER Target
    Hostname or IP address to scan.
.PARAMETER Ports
    Array of port numbers to test.
.EXAMPLE
    .\06-Test-PortScan.ps1 -Target "192.168.1.1" -Ports 22,80,443,3389
#>

param(
    [Parameter(Mandatory)]
    [string]$Target,

    [Parameter(Mandatory)]
    [int[]]$Ports
)

foreach ($port in $Ports) {
    $result = Test-NetConnection -ComputerName $Target -Port $port -WarningAction SilentlyContinue

    [PSCustomObject]@{
        Target = $Target
        Port   = $port
        Open   = $result.TcpTestSucceeded
    }
}
