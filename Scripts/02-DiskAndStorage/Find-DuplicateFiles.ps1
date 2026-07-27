<#
.SYNOPSIS
    Finds duplicate files by content hash and reports the space they waste.

.DESCRIPTION
    Groups candidate files by size first (cheap), then hashes only the groups that could
    possibly contain duplicates. This avoids hashing an entire drive. Optionally deletes all
    but the oldest copy of each duplicate set.

.PARAMETER Path
    Folder to scan. Defaults to the current directory.

.PARAMETER MinimumSizeKB
    Ignore files smaller than this. Default 100 KB.

.PARAMETER Algorithm
    Hash algorithm. Default SHA256.

.PARAMETER RemoveDuplicates
    Delete every copy except the oldest in each set. Honours -WhatIf and -Confirm.

.EXAMPLE
    .\Find-DuplicateFiles.ps1 -Path D:\Photos

.EXAMPLE
    .\Find-DuplicateFiles.ps1 -Path D:\Photos -RemoveDuplicates -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Always review the report before using -RemoveDuplicates.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$Path = (Get-Location).Path,
    [int]$MinimumSizeKB = 100,
    [ValidateSet('MD5', 'SHA1', 'SHA256', 'SHA512')]
    [string]$Algorithm = 'SHA256',
    [switch]$RemoveDuplicates
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}

Write-Verbose 'Enumerating files...'
$candidates = Get-ChildItem -LiteralPath $Path -File -Recurse -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Length -ge ($MinimumSizeKB * 1KB) }

Write-Verbose "$($candidates.Count) file(s) above the size floor."

# Only files sharing an exact byte length can be duplicates.
$sizeGroups = $candidates | Group-Object Length | Where-Object Count -gt 1
Write-Verbose "$($sizeGroups.Count) size group(s) worth hashing."

$hashTable = @{}
$processed = 0
$toHash    = ($sizeGroups | Measure-Object -Property Count -Sum).Sum

foreach ($group in $sizeGroups) {
    foreach ($file in $group.Group) {
        $processed++
        Write-Progress -Activity 'Hashing candidates' -Status $file.Name `
            -PercentComplete (($processed / [math]::Max($toHash, 1)) * 100)
        try {
            $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm $Algorithm -ErrorAction Stop).Hash
            if (-not $hashTable.ContainsKey($hash)) {
                $hashTable[$hash] = [System.Collections.Generic.List[object]]::new()
            }
            $hashTable[$hash].Add($file)
        }
        catch {
            Write-Warning "Could not hash '$($file.FullName)': $($_.Exception.Message)"
        }
    }
}
Write-Progress -Activity 'Hashing candidates' -Completed

$setNumber = 0
$wasted    = 0L

foreach ($entry in $hashTable.GetEnumerator() | Where-Object { $_.Value.Count -gt 1 }) {
    $setNumber++
    $ordered = $entry.Value | Sort-Object CreationTime
    $keep    = $ordered[0]
    $extras  = $ordered | Select-Object -Skip 1
    $wasted += ($extras | Measure-Object -Property Length -Sum).Sum

    foreach ($file in $ordered) {
        $isOriginal = $file.FullName -eq $keep.FullName

        [pscustomobject]@{
            DuplicateSet = $setNumber
            Role         = if ($isOriginal) { 'Keep (oldest)' } else { 'Duplicate' }
            Name         = $file.Name
            SizeMB       = [math]::Round($file.Length / 1MB, 3)
            CreationTime = $file.CreationTime
            Hash         = $entry.Key
            FullName     = $file.FullName
        }

        if ($RemoveDuplicates -and -not $isOriginal) {
            if ($PSCmdlet.ShouldProcess($file.FullName, 'Delete duplicate')) {
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Continue
            }
        }
    }
}

Write-Host ("{0} duplicate set(s) found, {1} MB recoverable." -f $setNumber, [math]::Round($wasted / 1MB, 2)) -ForegroundColor Yellow
