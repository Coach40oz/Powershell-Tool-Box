<#
.SYNOPSIS
    Continuously monitors latency to a target with timestamped output.
.DESCRIPTION
    Pings a target at intervals and logs response times, useful for diagnosing intermittent issues.
.PARAMETER Target
    Hostname or IP to monitor.
.PARAMETER IntervalSeconds
    Seconds between pings. Default 2.
.PARAMETER Count
    Number of pings to send. Default 50.
.EXAMPLE
    .\10-Watch-NetworkLatency.ps1 -Target "8.8.8.8" -Count 100
#>

param(
    [Parameter(Mandatory)]
    [string]$Target,

    [int]$IntervalSeconds = 2,
    [int]$Count = 50
)

Write-Host "Monitoring latency to $Target ($Count pings, every ${IntervalSeconds}s)..." -ForegroundColor Cyan

for ($i = 1; $i -le $Count; $i++) {
    $ping = Test-Connection -ComputerName $Target -Count 1 -ErrorAction SilentlyContinue

    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    if ($ping) {
        $latency = $ping.ResponseTime
        $color = if ($latency -gt 100) { "Red" } elseif ($latency -gt 50) { "Yellow" } else { "Green" }
        Write-Host "[$timestamp] Reply from $Target - ${latency}ms" -ForegroundColor $color
    }
    else {
        Write-Host "[$timestamp] Request to $Target timed out" -ForegroundColor Red
    }

    if ($i -lt $Count) { Start-Sleep -Seconds $IntervalSeconds }
}
