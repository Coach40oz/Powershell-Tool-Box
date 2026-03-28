<#
.SYNOPSIS
    Shows the top processes by CPU and memory usage.
.DESCRIPTION
    Lists the top N processes sorted by CPU time or working set memory.
.PARAMETER Top
    Number of processes to display. Default 10.
.EXAMPLE
    .\05-Get-TopProcesses.ps1
    .\05-Get-TopProcesses.ps1 -Top 20
#>

param(
    [int]$Top = 10
)

Write-Host "`n=== Top $Top Processes by CPU Time ===" -ForegroundColor Cyan
Get-Process |
    Sort-Object CPU -Descending |
    Select-Object -First $Top -Property Name, Id,
        @{N='CPU_Seconds';E={[math]::Round($_.CPU, 2)}},
        @{N='Memory_MB';E={[math]::Round($_.WorkingSet64 / 1MB, 2)}} |
    Format-Table -AutoSize

Write-Host "=== Top $Top Processes by Memory ===" -ForegroundColor Cyan
Get-Process |
    Sort-Object WorkingSet64 -Descending |
    Select-Object -First $Top -Property Name, Id,
        @{N='Memory_MB';E={[math]::Round($_.WorkingSet64 / 1MB, 2)}},
        @{N='CPU_Seconds';E={[math]::Round($_.CPU, 2)}} |
    Format-Table -AutoSize
