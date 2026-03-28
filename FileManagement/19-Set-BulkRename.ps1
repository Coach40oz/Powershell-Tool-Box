<#
.SYNOPSIS
    Bulk renames files in a directory using a find-and-replace pattern.
.DESCRIPTION
    Renames files by replacing a string pattern in filenames. Supports -WhatIf for safe preview.
.PARAMETER Path
    Directory containing files to rename.
.PARAMETER Find
    String to search for in filenames.
.PARAMETER Replace
    String to replace the found text with.
.EXAMPLE
    .\19-Set-BulkRename.ps1 -Path "C:\Photos" -Find "IMG_" -Replace "Vacation2025_" -WhatIf
    .\19-Set-BulkRename.ps1 -Path "C:\Photos" -Find "IMG_" -Replace "Vacation2025_"
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$Path,

    [Parameter(Mandatory)]
    [string]$Find,

    [Parameter(Mandatory)]
    [string]$Replace
)

$files = Get-ChildItem -Path $Path -File | Where-Object { $_.Name -match [regex]::Escape($Find) }

if ($files.Count -eq 0) {
    Write-Host "No files found matching '$Find' in $Path" -ForegroundColor Yellow
    return
}

foreach ($file in $files) {
    $newName = $file.Name -replace [regex]::Escape($Find), $Replace

    if ($PSCmdlet.ShouldProcess($file.Name, "Rename to $newName")) {
        Rename-Item -Path $file.FullName -NewName $newName
        Write-Host "Renamed: $($file.Name) -> $newName" -ForegroundColor Green
    }
}
