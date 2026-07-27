<#
.SYNOPSIS
    Finds the largest files under a path so you can work out where the disk went.

.DESCRIPTION
    Recursively scans a folder, filters by minimum size and optional age, and returns the
    biggest offenders sorted largest first. Long paths and access-denied folders are skipped
    with a warning rather than aborting the scan.

.PARAMETER Path
    Root folder to scan. Defaults to C:\.

.PARAMETER MinimumSizeMB
    Ignore files smaller than this. Default 100.

.PARAMETER Top
    Number of files to return. Default 50.

.PARAMETER OlderThanDays
    Only include files not modified in this many days.

.PARAMETER Extension
    Restrict the scan to these extensions, e.g. '.iso','.zip'.

.EXAMPLE
    .\Find-LargeFiles.ps1 -Path D:\Shares -MinimumSizeMB 500 -Top 25

.EXAMPLE
    .\Find-LargeFiles.ps1 -Path C:\Users -OlderThanDays 365 | Export-Csv .\big-old.csv -NoTypeInformation

.NOTES
    Part of the PowerShell Tool Box. Run elevated to see protected folders.
#>
[CmdletBinding()]
param(
    [string]$Path = 'C:\',
    [double]$MinimumSizeMB = 100,
    [int]$Top = 50,
    [int]$OlderThanDays,
    [string[]]$Extension
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}

$minBytes = $MinimumSizeMB * 1MB
$cutoff   = if ($PSBoundParameters.ContainsKey('OlderThanDays')) { (Get-Date).AddDays(-$OlderThanDays) } else { $null }

Write-Verbose "Scanning $Path for files over $MinimumSizeMB MB..."

$files = Get-ChildItem -LiteralPath $Path -File -Recurse -Force -ErrorAction SilentlyContinue -ErrorVariable scanErrors |
    Where-Object {
        $_.Length -ge $minBytes -and
        (-not $cutoff -or $_.LastWriteTime -lt $cutoff) -and
        (-not $Extension -or $Extension -contains $_.Extension)
    }

if ($scanErrors) {
    Write-Warning "$($scanErrors.Count) path(s) could not be read (access denied or path too long)."
}

$files |
    Sort-Object Length -Descending |
    Select-Object -First $Top |
    ForEach-Object {
        [pscustomobject]@{
            Name          = $_.Name
            SizeMB        = [math]::Round($_.Length / 1MB, 2)
            SizeGB        = [math]::Round($_.Length / 1GB, 3)
            LastWriteTime = $_.LastWriteTime
            AgeDays       = [math]::Round(((Get-Date) - $_.LastWriteTime).TotalDays, 0)
            Extension     = $_.Extension
            Directory     = $_.DirectoryName
            FullName      = $_.FullName
        }
    }
