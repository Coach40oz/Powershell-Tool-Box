<#
.SYNOPSIS
    Monitors critical services and alerts if any stop running.
.DESCRIPTION
    Checks a list of services at intervals and notifies when a service is not running.
.PARAMETER Services
    Array of service names to monitor.
.PARAMETER IntervalSeconds
    Polling interval. Default 60.
.EXAMPLE
    .\31-Watch-ServiceStatus.ps1 -Services "Spooler","W32Time","BITS"
#>

param(
    [Parameter(Mandatory)]
    [string[]]$Services,

    [int]$IntervalSeconds = 60
)

Write-Host "Monitoring services: $($Services -join ', ')" -ForegroundColor Cyan
Write-Host "Checking every $IntervalSeconds seconds (Ctrl+C to stop)..." -ForegroundColor Cyan

while ($true) {
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

    foreach ($svc in $Services) {
        $service = Get-Service -Name $svc -ErrorAction SilentlyContinue

        if (-not $service) {
            Write-Host "[$timestamp] WARNING: Service '$svc' not found!" -ForegroundColor Red
        }
        elseif ($service.Status -ne 'Running') {
            Write-Host "[$timestamp] ALERT: '$($service.DisplayName)' is $($service.Status)" -ForegroundColor Red
        }
        else {
            Write-Host "[$timestamp] OK: '$($service.DisplayName)' is Running" -ForegroundColor Green
        }
    }

    Start-Sleep -Seconds $IntervalSeconds
}
