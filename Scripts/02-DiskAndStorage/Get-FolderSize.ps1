<#
.SYNOPSIS
    Measures the size of subfolders under a path and shows what is consuming space.

.DESCRIPTION
    Produces a WinDirStat-style breakdown from the command line: size, file count and share
    of the total for each immediate subfolder, sorted largest first.

.PARAMETER Path
    Parent folder to analyse. Defaults to the current directory.

.PARAMETER Top
    Limit output to the largest N folders.

.PARAMETER IncludeRootFiles
    Also report the total size of loose files sitting directly in the root path.

.EXAMPLE
    .\Get-FolderSize.ps1 -Path C:\Users -Top 10

.EXAMPLE
    .\Get-FolderSize.ps1 -Path D:\Data | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Large trees take a while; use -Verbose to watch progress.
#>
[CmdletBinding()]
param(
    [string]$Path = (Get-Location).Path,
    [int]$Top,
    [switch]$IncludeRootFiles
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}

$folders = Get-ChildItem -LiteralPath $Path -Directory -Force -ErrorAction SilentlyContinue
$results = [System.Collections.Generic.List[object]]::new()
$counter = 0

foreach ($folder in $folders) {
    $counter++
    Write-Progress -Activity 'Measuring folders' -Status $folder.Name `
        -PercentComplete (($counter / [math]::Max($folders.Count, 1)) * 100)
    Write-Verbose "Measuring $($folder.FullName)"

    $measure = Get-ChildItem -LiteralPath $folder.FullName -File -Recurse -Force -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum

    $results.Add([pscustomobject]@{
        Name      = $folder.Name
        SizeBytes = [long]($measure.Sum)
        SizeMB    = [math]::Round(($measure.Sum) / 1MB, 2)
        SizeGB    = [math]::Round(($measure.Sum) / 1GB, 3)
        FileCount = $measure.Count
        FullName  = $folder.FullName
    })
}

if ($IncludeRootFiles) {
    $rootMeasure = Get-ChildItem -LiteralPath $Path -File -Force -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum
    if ($rootMeasure.Count -gt 0) {
        $results.Add([pscustomobject]@{
            Name      = '(files in root)'
            SizeBytes = [long]($rootMeasure.Sum)
            SizeMB    = [math]::Round(($rootMeasure.Sum) / 1MB, 2)
            SizeGB    = [math]::Round(($rootMeasure.Sum) / 1GB, 3)
            FileCount = $rootMeasure.Count
            FullName  = $Path
        })
    }
}

Write-Progress -Activity 'Measuring folders' -Completed

$total = ($results | Measure-Object -Property SizeBytes -Sum).Sum
$output = $results | Sort-Object SizeBytes -Descending
if ($Top) { $output = $output | Select-Object -First $Top }

$output | ForEach-Object {
    $_ | Add-Member -NotePropertyName PercentOfTotal `
        -NotePropertyValue $(if ($total) { [math]::Round(($_.SizeBytes / $total) * 100, 1) } else { 0 }) -PassThru
} | Select-Object Name, SizeMB, SizeGB, FileCount, PercentOfTotal, FullName
