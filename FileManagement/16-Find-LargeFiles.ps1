<#
.SYNOPSIS
    Finds the largest files in a directory tree.
.DESCRIPTION
    Recursively scans a path and reports files exceeding a size threshold, sorted by size.
.PARAMETER Path
    Root directory to scan. Default is C:\.
.PARAMETER MinSizeMB
    Minimum file size in MB to include. Default 100.
.PARAMETER Top
    Number of results to return. Default 25.
.EXAMPLE
    .\16-Find-LargeFiles.ps1 -Path "D:\Data" -MinSizeMB 50
#>

param(
    [string]$Path = "C:\",
    [int]$MinSizeMB = 100,
    [int]$Top = 25
)

Write-Host "Scanning $Path for files larger than ${MinSizeMB}MB..." -ForegroundColor Cyan

Get-ChildItem -Path $Path -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Length -ge ($MinSizeMB * 1MB) } |
    Sort-Object Length -Descending |
    Select-Object -First $Top -Property `
        @{N='Size_MB'; E={[math]::Round($_.Length / 1MB, 2)}},
        FullName,
        LastWriteTime |
    Format-Table -AutoSize
