<#
.SYNOPSIS
    Reports current system memory usage with per-process breakdown.
.DESCRIPTION
    Shows total, used, and available physical memory, plus the top memory-consuming processes.
.PARAMETER Top
    Number of top processes to display. Default 10.
.EXAMPLE
    .\32-Get-MemoryUsageReport.ps1
#>

param(
    [int]$Top = 10
)

$os = Get-CimInstance -ClassName Win32_OperatingSystem
$totalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
$freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
$usedGB = [math]::Round($totalGB - $freeGB, 2)
$usedPercent = [math]::Round(($usedGB / $totalGB) * 100, 1)

$color = if ($usedPercent -gt 90) { "Red" } elseif ($usedPercent -gt 75) { "Yellow" } else { "Green" }

Write-Host "`n=== System Memory ===" -ForegroundColor Cyan
Write-Host "Total: ${totalGB} GB | Used: ${usedGB} GB (${usedPercent}%) | Free: ${freeGB} GB" -ForegroundColor $color

Write-Host "`n=== Top $Top Processes by Memory ===" -ForegroundColor Cyan
Get-Process | Sort-Object WorkingSet64 -Descending |
    Select-Object -First $Top -Property Name, Id,
        @{N='Memory_MB'; E={[math]::Round($_.WorkingSet64 / 1MB, 2)}},
        @{N='PercentOfTotal'; E={[math]::Round(($_.WorkingSet64 / ($os.TotalVisibleMemorySize * 1KB)) * 100, 2)}} |
    Format-Table -AutoSize
