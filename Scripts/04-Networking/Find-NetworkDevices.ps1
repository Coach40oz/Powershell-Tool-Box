<#
.SYNOPSIS
    Discovers live hosts on a subnet and resolves their names and MAC addresses.

.DESCRIPTION
    Sweeps an IPv4 range with parallel pings, then enriches each responder with reverse DNS
    and its ARP-table MAC address, including a vendor guess from the OUI prefix. Useful for
    finding the device that took your IP or building a quick inventory of a small LAN.

.PARAMETER Subnet
    Subnet prefix such as '192.168.1'. Defaults to the local machine's primary subnet.

.PARAMETER Start
    First host octet to scan. Default 1.

.PARAMETER End
    Last host octet to scan. Default 254.

.PARAMETER TimeoutMilliseconds
    Ping timeout per host. Default 500.

.PARAMETER ResolveNames
    Attempt reverse DNS on responders. Default on.

.EXAMPLE
    .\Find-NetworkDevices.ps1

.EXAMPLE
    .\Find-NetworkDevices.ps1 -Subnet 10.0.5 -Start 1 -End 50 | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Only scan networks you administer or have permission
    to scan. Devices with ICMP disabled will not appear.
#>
[CmdletBinding()]
param(
    [string]$Subnet,
    [ValidateRange(1, 254)][int]$Start = 1,
    [ValidateRange(1, 254)][int]$End = 254,
    [ValidateRange(50, 10000)][int]$TimeoutMilliseconds = 500,
    [bool]$ResolveNames = $true
)

if (-not $Subnet) {
    $localIp = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
        Select-Object -First 1).IPAddress
    if (-not $localIp) { throw 'Could not determine the local subnet. Specify -Subnet.' }
    $Subnet = ($localIp -split '\.')[0..2] -join '.'
    Write-Verbose "Detected subnet: $Subnet.0/24"
}

if ($End -lt $Start) { throw '-End must be greater than or equal to -Start.' }

Write-Host "Sweeping $Subnet.$Start - $Subnet.$End ..." -ForegroundColor Cyan

# Fire all pings at once, then collect. Far faster than a sequential loop.
$pings = @{}
foreach ($octet in $Start..$End) {
    $ip = "$Subnet.$octet"
    $ping = [System.Net.NetworkInformation.Ping]::new()
    $pings[$ip] = @{
        Ping = $ping
        Task = $ping.SendPingAsync($ip, $TimeoutMilliseconds)
    }
}

$live = [System.Collections.Generic.List[object]]::new()
$done = 0
foreach ($entry in $pings.GetEnumerator()) {
    $done++
    Write-Progress -Activity 'Sweeping subnet' -Status $entry.Key `
        -PercentComplete (($done / $pings.Count) * 100)
    try {
        $reply = $entry.Value.Task.GetAwaiter().GetResult()
        if ($reply.Status -eq 'Success') {
            $live.Add([pscustomobject]@{ IPAddress = $entry.Key; LatencyMs = $reply.RoundtripTime })
        }
    }
    catch { }
    finally { $entry.Value.Ping.Dispose() }
}
Write-Progress -Activity 'Sweeping subnet' -Completed

Write-Verbose "$($live.Count) host(s) responded. Resolving details..."

# ARP table gives MACs for anything we just talked to.
$arpTable = @{}
try {
    Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop |
        Where-Object { $_.LinkLayerAddress -and $_.State -ne 'Unreachable' } |
        ForEach-Object { $arpTable[$_.IPAddress] = $_.LinkLayerAddress }
}
catch {
    # Fall back to parsing arp.exe on older systems.
    (arp -a) | ForEach-Object {
        if ($_ -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+([\da-fA-F-]{17})') {
            $arpTable[$Matches[1]] = $Matches[2].ToUpper()
        }
    }
}

foreach ($host_ in ($live | Sort-Object { [version]$_.IPAddress })) {
    $name = if ($ResolveNames) {
        try { [System.Net.Dns]::GetHostEntry($host_.IPAddress).HostName } catch { $null }
    } else { $null }

    $mac = $arpTable[$host_.IPAddress]

    [pscustomobject]@{
        IPAddress  = $host_.IPAddress
        HostName   = $name
        MacAddress = $mac
        OuiPrefix  = if ($mac) { ($mac -replace '[:-]', '').Substring(0, 6) } else { $null }
        LatencyMs  = $host_.LatencyMs
        ScannedOn  = Get-Date
    }
}

Write-Host "$($live.Count) live host(s) found on $Subnet.0/24." -ForegroundColor Green
