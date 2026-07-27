<#
.SYNOPSIS
    Traces the route to a destination and measures latency and loss at every hop.

.DESCRIPTION
    A tracert that keeps going: it discovers the path, then repeatedly probes each hop so
    you can see which one is actually introducing latency or dropping packets. This is how
    you prove the problem is three hops upstream and not your firewall.

.PARAMETER Destination
    Host name or IP address to trace to.

.PARAMETER MaxHops
    Maximum TTL. Default 30.

.PARAMETER ProbeCount
    Probes sent to each discovered hop for the statistics pass. Default 10.

.PARAMETER TimeoutMilliseconds
    Per-probe timeout. Default 1000.

.PARAMETER ResolveNames
    Resolve hop IPs to host names. Default on; turn off for a faster trace.

.EXAMPLE
    .\Trace-NetworkPath.ps1 -Destination www.microsoft.com

.EXAMPLE
    .\Trace-NetworkPath.ps1 -Destination 10.0.0.1 -ProbeCount 25 | Where-Object LossPercent -gt 0

.NOTES
    Part of the PowerShell Tool Box. Many routers rate-limit or ignore ICMP TTL-expired
    replies, so a hop showing loss is not automatically the fault.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)][string]$Destination,
    [ValidateRange(1, 64)][int]$MaxHops = 30,
    [ValidateRange(1, 500)][int]$ProbeCount = 10,
    [ValidateRange(100, 30000)][int]$TimeoutMilliseconds = 1000,
    [bool]$ResolveNames = $true
)

try {
    $targetIp = ([System.Net.Dns]::GetHostAddresses($Destination) |
        Where-Object AddressFamily -eq 'InterNetwork' | Select-Object -First 1).IPAddressToString
}
catch {
    throw "Could not resolve '$Destination': $($_.Exception.Message)"
}

Write-Host "Tracing route to $Destination [$targetIp], max $MaxHops hops..." -ForegroundColor Cyan

# --- Pass 1: discover the path -------------------------------------------------
$hops   = [System.Collections.Generic.List[object]]::new()
$buffer = [byte[]](1..32)

for ($ttl = 1; $ttl -le $MaxHops; $ttl++) {
    $ping    = [System.Net.NetworkInformation.Ping]::new()
    $options = [System.Net.NetworkInformation.PingOptions]::new($ttl, $true)

    try {
        $reply = $ping.Send($targetIp, $TimeoutMilliseconds, $buffer, $options)
        $address = if ($reply.Address) { $reply.Address.ToString() } else { $null }

        $hops.Add([pscustomobject]@{
            Hop     = $ttl
            Address = $address
            Status  = $reply.Status
        })

        Write-Verbose "Hop $ttl : $address ($($reply.Status))"

        if ($reply.Status -eq 'Success') { break }
    }
    catch {
        $hops.Add([pscustomobject]@{ Hop = $ttl; Address = $null; Status = 'Error' })
    }
    finally { $ping.Dispose() }
}

# --- Pass 2: measure each responding hop --------------------------------------
foreach ($hop in $hops) {
    if (-not $hop.Address) {
        [pscustomobject]@{
            Hop         = $hop.Hop
            Address     = '*'
            HostName    = $null
            Sent        = 0
            Received    = 0
            LossPercent = $null
            AvgMs       = $null
            MinMs       = $null
            MaxMs       = $null
            Note        = 'No reply (hop hidden or ICMP filtered)'
        }
        continue
    }

    Write-Progress -Activity 'Measuring hops' -Status "Hop $($hop.Hop): $($hop.Address)" `
        -PercentComplete (($hop.Hop / $hops.Count) * 100)

    $times    = [System.Collections.Generic.List[double]]::new()
    $received = 0
    $ping     = [System.Net.NetworkInformation.Ping]::new()

    try {
        for ($i = 0; $i -lt $ProbeCount; $i++) {
            try {
                $r = $ping.Send($hop.Address, $TimeoutMilliseconds)
                if ($r.Status -eq 'Success') {
                    $received++
                    $times.Add($r.RoundtripTime)
                }
            }
            catch { }
        }
    }
    finally { $ping.Dispose() }

    $hostName = if ($ResolveNames) {
        try { [System.Net.Dns]::GetHostEntry($hop.Address).HostName } catch { $null }
    } else { $null }

    $loss = [math]::Round((($ProbeCount - $received) / $ProbeCount) * 100, 1)

    [pscustomobject]@{
        Hop         = $hop.Hop
        Address     = $hop.Address
        HostName    = $hostName
        Sent        = $ProbeCount
        Received    = $received
        LossPercent = $loss
        AvgMs       = if ($times.Count) { [math]::Round(($times | Measure-Object -Average).Average, 1) } else { $null }
        MinMs       = if ($times.Count) { ($times | Measure-Object -Minimum).Minimum } else { $null }
        MaxMs       = if ($times.Count) { ($times | Measure-Object -Maximum).Maximum } else { $null }
        Note        = if ($loss -eq 100) { 'Does not reply to direct ping (may still forward fine)' }
                      elseif ($loss -gt 20) { 'High loss at this hop' }
                      else { $null }
    }
}
Write-Progress -Activity 'Measuring hops' -Completed
