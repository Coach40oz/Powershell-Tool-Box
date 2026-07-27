<#
.SYNOPSIS
    Reports who owns the files in a tree and flags orphaned SIDs.

.DESCRIPTION
    Walks a folder collecting the NTFS owner of every item. Useful for chargeback on shared
    storage, for finding files owned by deleted accounts (which show as raw SIDs), and for
    spotting files owned by an account that should not have created them.

.PARAMETER Path
    Folder to scan.

.PARAMETER Owner
    Filter to a specific owner, e.g. 'CORP\jdoe'. Wildcards supported.

.PARAMETER Summary
    Return one row per owner with file counts and total size instead of one row per file.

.PARAMETER OrphanedOnly
    Return only items whose owner could not be resolved to a name (deleted account).

.EXAMPLE
    .\Get-FileOwnerReport.ps1 -Path D:\Shares -Summary

.EXAMPLE
    .\Get-FileOwnerReport.ps1 -Path D:\Shares -OrphanedOnly

.NOTES
    Part of the PowerShell Tool Box. Owner lookups are slow on very large trees.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Owner = '*',
    [switch]$Summary,
    [switch]$OrphanedOnly
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}

$files = Get-ChildItem -LiteralPath $Path -File -Recurse -Force -ErrorAction SilentlyContinue
Write-Verbose "Resolving owners for $($files.Count) file(s)..."

$results = [System.Collections.Generic.List[object]]::new()
$i = 0

foreach ($file in $files) {
    $i++
    if ($i % 250 -eq 0) {
        Write-Progress -Activity 'Resolving owners' -Status "$i of $($files.Count)" `
            -PercentComplete (($i / [math]::Max($files.Count, 1)) * 100)
    }

    $fileOwner = try {
        (Get-Acl -LiteralPath $file.FullName -ErrorAction Stop).Owner
    } catch { 'Unresolved' }

    # A raw SID means the account no longer exists in the directory.
    $isOrphan = $fileOwner -match '^S-1-[0-9-]+$' -or $fileOwner -eq 'Unresolved'

    if ($OrphanedOnly -and -not $isOrphan) { continue }
    if ($fileOwner -notlike $Owner) { continue }

    $results.Add([pscustomobject]@{
        Owner         = $fileOwner
        Orphaned      = $isOrphan
        Name          = $file.Name
        SizeMB        = [math]::Round($file.Length / 1MB, 3)
        SizeBytes     = $file.Length
        LastWriteTime = $file.LastWriteTime
        FullName      = $file.FullName
    })
}
Write-Progress -Activity 'Resolving owners' -Completed

if ($Summary) {
    $results | Group-Object Owner | ForEach-Object {
        $bytes = ($_.Group | Measure-Object -Property SizeBytes -Sum).Sum
        [pscustomobject]@{
            Owner       = $_.Name
            FileCount   = $_.Count
            TotalMB     = [math]::Round($bytes / 1MB, 2)
            TotalGB     = [math]::Round($bytes / 1GB, 3)
            Orphaned    = $_.Group[0].Orphaned
            NewestFile  = ($_.Group | Sort-Object LastWriteTime | Select-Object -Last 1).LastWriteTime
        }
    } | Sort-Object TotalMB -Descending
}
else {
    $results
}
