<#
.SYNOPSIS
    Cleans up temporary files and reclaims disk space.
.DESCRIPTION
    Removes files from common temp directories and optional browser caches.
.PARAMETER IncludeBrowserCache
    Also clears browser cache folders.
.EXAMPLE
    .\30-Clear-TempFiles.ps1
    .\30-Clear-TempFiles.ps1 -IncludeBrowserCache
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$IncludeBrowserCache
)

$paths = @(
    "$env:TEMP",
    "C:\Windows\Temp",
    "C:\Windows\Prefetch"
)

if ($IncludeBrowserCache) {
    $paths += @(
        "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache",
        "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Cache"
    )
}

$totalFreed = 0

foreach ($path in $paths) {
    if (-not (Test-Path $path)) { continue }

    $files = Get-ChildItem -Path $path -Recurse -File -ErrorAction SilentlyContinue
    $sizeBefore = ($files | Measure-Object Length -Sum).Sum

    foreach ($file in $files) {
        try {
            Remove-Item -Path $file.FullName -Force -ErrorAction SilentlyContinue
        }
        catch { continue }
    }

    $freed = $sizeBefore - ((Get-ChildItem -Path $path -Recurse -File -ErrorAction SilentlyContinue |
        Measure-Object Length -Sum).Sum)
    $totalFreed += [math]::Max(0, $freed)

    Write-Host "Cleaned: $path" -ForegroundColor Green
}

Write-Host "`nTotal space freed: $([math]::Round($totalFreed / 1MB, 2)) MB" -ForegroundColor Cyan
