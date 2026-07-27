<#
.SYNOPSIS
    Measures download throughput and latency against public test endpoints.

.DESCRIPTION
    Downloads a test payload and times it to estimate available bandwidth, and separately
    measures latency and jitter with a ping series. This is a sanity check, not a
    calibrated speed test: a single stream over one connection will usually read lower than
    a browser-based test that opens many parallel connections.

.PARAMETER SizeMB
    Size of the download payload. Default 10.

.PARAMETER LatencyTarget
    Host used for the latency and jitter measurement. Default 8.8.8.8.

.PARAMETER PingCount
    Number of latency probes. Default 20.

.PARAMETER Iterations
    Repeat the download test this many times and average. Default 1.

.EXAMPLE
    .\Test-InternetSpeed.ps1

.EXAMPLE
    .\Test-InternetSpeed.ps1 -SizeMB 50 -Iterations 3

.NOTES
    Part of the PowerShell Tool Box. Requires outbound HTTPS.
#>
[CmdletBinding()]
param(
    [ValidateSet(1, 10, 50, 100)][int]$SizeMB = 10,
    [string]$LatencyTarget = '8.8.8.8',
    [ValidateRange(1, 200)][int]$PingCount = 20,
    [ValidateRange(1, 10)][int]$Iterations = 1
)

try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

# --- Latency and jitter --------------------------------------------------------
Write-Host "Measuring latency to $LatencyTarget ..." -ForegroundColor Cyan
$ping  = [System.Net.NetworkInformation.Ping]::new()
$times = [System.Collections.Generic.List[double]]::new()

try {
    for ($i = 0; $i -lt $PingCount; $i++) {
        try {
            $reply = $ping.Send($LatencyTarget, 2000)
            if ($reply.Status -eq 'Success') { $times.Add($reply.RoundtripTime) }
        }
        catch { }
        Write-Progress -Activity 'Latency test' -PercentComplete (($i / $PingCount) * 100)
    }
}
finally {
    $ping.Dispose()
    Write-Progress -Activity 'Latency test' -Completed
}

# Jitter is the mean absolute difference between consecutive samples.
$jitter = $null
if ($times.Count -gt 1) {
    $deltas = for ($i = 1; $i -lt $times.Count; $i++) { [math]::Abs($times[$i] - $times[$i - 1]) }
    $jitter = [math]::Round(($deltas | Measure-Object -Average).Average, 2)
}

# --- Download throughput -------------------------------------------------------
$url = "https://speed.cloudflare.com/__down?bytes=$($SizeMB * 1MB)"
Write-Host "Downloading $SizeMB MB test payload ($Iterations iteration(s)) ..." -ForegroundColor Cyan

$speeds = [System.Collections.Generic.List[double]]::new()

for ($run = 1; $run -le $Iterations; $run++) {
    $tempFile = Join-Path $env:TEMP ("speedtest-{0}.tmp" -f [guid]::NewGuid().ToString('N'))
    try {
        $client = [System.Net.WebClient]::new()
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $client.DownloadFile($url, $tempFile)
        $sw.Stop()

        $bytes = (Get-Item -LiteralPath $tempFile).Length
        $mbps  = (($bytes * 8) / 1MB) / $sw.Elapsed.TotalSeconds
        $speeds.Add($mbps)
        Write-Verbose ("Iteration {0}: {1:N2} Mbps" -f $run, $mbps)
    }
    catch {
        Write-Warning "Download iteration $run failed: $($_.Exception.Message)"
    }
    finally {
        if ($client) { $client.Dispose() }
        Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
    }
}

if ($speeds.Count -eq 0) {
    throw 'All download attempts failed. Check outbound HTTPS access and any proxy configuration.'
}

[pscustomobject]@{
    DownloadMbps      = [math]::Round(($speeds | Measure-Object -Average).Average, 2)
    DownloadPeakMbps  = [math]::Round(($speeds | Measure-Object -Maximum).Maximum, 2)
    DownloadMegaBytes = [math]::Round((($speeds | Measure-Object -Average).Average) / 8, 2)
    PayloadMB       = $SizeMB
    Iterations      = $Iterations
    LatencyAvgMs    = if ($times.Count) { [math]::Round(($times | Measure-Object -Average).Average, 1) } else { $null }
    LatencyMinMs    = if ($times.Count) { ($times | Measure-Object -Minimum).Minimum } else { $null }
    LatencyMaxMs    = if ($times.Count) { ($times | Measure-Object -Maximum).Maximum } else { $null }
    JitterMs        = $jitter
    PacketLossPct   = [math]::Round((($PingCount - $times.Count) / $PingCount) * 100, 1)
    TestedOn        = Get-Date
}
