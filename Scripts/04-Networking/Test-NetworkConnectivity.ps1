<#
.SYNOPSIS
    Runs a layered connectivity test: adapter, gateway, DNS, internet and named targets.

.DESCRIPTION
    Works through the network stack in order so the first failure tells you where the
    problem is, instead of just "no internet". Checks link state, IP configuration, default
    gateway, DNS resolution, outbound internet and any extra hosts you name.

.PARAMETER Target
    Additional hosts to test, e.g. 'fileserver','10.0.0.5'.

.PARAMETER Port
    TCP ports to test against each target. Default 443.

.PARAMETER TimeoutMilliseconds
    Per-connection timeout for the TCP tests. Default 3000.

.EXAMPLE
    .\Test-NetworkConnectivity.ps1

.EXAMPLE
    .\Test-NetworkConnectivity.ps1 -Target fileserver,dc01 -Port 445,389

.NOTES
    Part of the PowerShell Tool Box. Works on Windows PowerShell 5.1 and PowerShell 7+.
#>
[CmdletBinding()]
param(
    [string[]]$Target,
    [int[]]$Port = @(443),
    [ValidateRange(100, 60000)][int]$TimeoutMilliseconds = 3000
)

function New-Result {
    param($Step, $TargetName, $Success, $Detail)
    [pscustomobject]@{
        Step     = $Step
        Target   = $TargetName
        Success  = [bool]$Success
        Detail   = $Detail
        TestedOn = Get-Date
    }
}

function Test-TcpPort {
    param([string]$ComputerName, [int]$TcpPort, [int]$Timeout)
    $client = [System.Net.Sockets.TcpClient]::new()
    try {
        $async = $client.BeginConnect($ComputerName, $TcpPort, $null, $null)
        if ($async.AsyncWaitHandle.WaitOne($Timeout, $false) -and $client.Connected) {
            $client.EndConnect($async)
            return $true
        }
        return $false
    }
    catch { return $false }
    finally { $client.Close() }
}

function Test-Ping {
    param([string]$ComputerName)
    Test-Connection -ComputerName $ComputerName -Count 2 -Quiet -ErrorAction SilentlyContinue
}

# --- 1. Link layer -------------------------------------------------------------
$adapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up'
New-Result -Step '1. Adapter' -TargetName 'Local' -Success ([bool]$adapters) -Detail $(
    if ($adapters) { ($adapters | ForEach-Object { "$($_.Name) ($($_.LinkSpeed))" }) -join ', ' }
    else { 'No adapters are up' })

if (-not $adapters) {
    Write-Warning 'No network adapter is up. Remaining tests skipped.'
    return
}

# --- 2. IP configuration -------------------------------------------------------
$config = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
    Where-Object { $_.IPv4DefaultGateway -or $_.IPv6DefaultGateway } |
    Select-Object -First 1

$ipv4     = ($config.IPv4Address.IPAddress | Select-Object -First 1)
$hasApipa = $ipv4 -like '169.254.*'
New-Result -Step '2. IP Address' -TargetName $ipv4 -Success (($null -ne $ipv4) -and -not $hasApipa) -Detail $(
    if ($hasApipa) { 'APIPA address - DHCP is not responding' }
    elseif ($ipv4) { "Interface: $($config.InterfaceAlias)" }
    else { 'No IPv4 address assigned' })

# --- 3. Default gateway --------------------------------------------------------
$gateway = $config.IPv4DefaultGateway.NextHop
if ($gateway) {
    $gwOk = Test-Ping -ComputerName $gateway
    New-Result -Step '3. Gateway' -TargetName $gateway -Success $gwOk -Detail $(
        if ($gwOk) { 'Gateway responds to ping' }
        else { 'Gateway unreachable - check cabling, VLAN or local firewall' })
}
else {
    New-Result -Step '3. Gateway' -TargetName 'None' -Success $false -Detail 'No default gateway configured'
}

# --- 4. DNS servers ------------------------------------------------------------
$dnsServers = ($config.DNSServer | Where-Object AddressFamily -eq 2).ServerAddresses
foreach ($dns in $dnsServers) {
    $dnsOk = Test-Ping -ComputerName $dns
    New-Result -Step '4. DNS Server' -TargetName $dns -Success $dnsOk -Detail $(
        if ($dnsOk) { 'Reachable' } else { 'No ICMP response (may still be serving DNS)' })
}

# --- 5. Name resolution --------------------------------------------------------
$resolveOk = try {
    $null = [System.Net.Dns]::GetHostEntry('www.microsoft.com')
    $true
} catch { $false }
New-Result -Step '5. DNS Resolution' -TargetName 'www.microsoft.com' -Success $resolveOk -Detail $(
    if ($resolveOk) { 'Name resolution working' } else { 'Cannot resolve public names' })

# --- 6/7. Internet -------------------------------------------------------------
$icmpOk = Test-Ping -ComputerName '8.8.8.8'
New-Result -Step '6. Internet (ICMP)' -TargetName '8.8.8.8' -Success $icmpOk -Detail $(
    if ($icmpOk) { 'Outbound ICMP works' } else { 'No ICMP reply - often blocked by policy, not necessarily a fault' })

$httpsOk = Test-TcpPort -ComputerName 'www.microsoft.com' -TcpPort 443 -Timeout $TimeoutMilliseconds
New-Result -Step '7. Internet (HTTPS)' -TargetName 'www.microsoft.com:443' -Success $httpsOk -Detail $(
    if ($httpsOk) { 'Outbound TCP 443 open' } else { 'Cannot reach the internet on 443' })

# --- 8/9. Named targets --------------------------------------------------------
foreach ($hostName in $Target) {
    $pingOk = Test-Ping -ComputerName $hostName
    New-Result -Step '8. Host Ping' -TargetName $hostName -Success $pingOk -Detail $(
        if ($pingOk) { 'Responds to ping' } else { 'No ping reply' })

    foreach ($p in $Port) {
        $tcpOk = Test-TcpPort -ComputerName $hostName -TcpPort $p -Timeout $TimeoutMilliseconds
        New-Result -Step '9. Host Port' -TargetName "${hostName}:${p}" -Success $tcpOk -Detail $(
            if ($tcpOk) { 'Port open' } else { 'Port closed or filtered' })
    }
}
