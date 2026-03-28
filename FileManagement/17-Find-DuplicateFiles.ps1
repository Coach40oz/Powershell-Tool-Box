<#
.SYNOPSIS
    Detects duplicate files by comparing file hashes.
.DESCRIPTION
    Scans a directory for files with identical content using SHA256 hashing.
.PARAMETER Path
    Directory to scan for duplicates.
.PARAMETER MinSizeKB
    Minimum file size in KB to consider. Default 1 (skip tiny files).
.EXAMPLE
    .\17-Find-DuplicateFiles.ps1 -Path "C:\Users\jsmith\Documents"
#>

param(
    [Parameter(Mandatory)]
    [string]$Path,

    [int]$MinSizeKB = 1
)

Write-Host "Scanning for duplicate files in $Path ..." -ForegroundColor Cyan

$files = Get-ChildItem -Path $Path -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Length -ge ($MinSizeKB * 1KB) }

$hashes = @{}
$duplicates = @()

foreach ($file in $files) {
    try {
        $hash = (Get-FileHash -Path $file.FullName -Algorithm SHA256).Hash

        if ($hashes.ContainsKey($hash)) {
            $duplicates += [PSCustomObject]@{
                Hash       = $hash.Substring(0, 12) + "..."
                Size_MB    = [math]::Round($file.Length / 1MB, 2)
                Original   = $hashes[$hash]
                Duplicate  = $file.FullName
            }
        }
        else {
            $hashes[$hash] = $file.FullName
        }
    }
    catch {
        continue
    }
}

if ($duplicates.Count -eq 0) {
    Write-Host "No duplicates found." -ForegroundColor Green
}
else {
    Write-Host "Found $($duplicates.Count) duplicate(s):" -ForegroundColor Yellow
    $duplicates | Format-Table -AutoSize
}
