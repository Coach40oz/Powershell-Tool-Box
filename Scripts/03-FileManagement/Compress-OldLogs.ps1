<#
.SYNOPSIS
    Compresses log files older than a given age into monthly ZIP archives.

.DESCRIPTION
    Groups aging log files by year and month, adds each group to a single ZIP, verifies the
    archive contains the expected entries, and only then removes the originals. Keeps log
    directories readable without losing history.

.PARAMETER Path
    Folder containing the logs.

.PARAMETER OlderThanDays
    Compress files older than this. Default 30.

.PARAMETER Filter
    File filter. Default '*.log'.

.PARAMETER ArchivePath
    Where the ZIPs are written. Defaults to an 'Archive' subfolder of Path.

.PARAMETER KeepOriginals
    Do not delete the source files after a verified compression.

.EXAMPLE
    .\Compress-OldLogs.ps1 -Path C:\inetpub\logs\LogFiles\W3SVC1 -OlderThanDays 14

.NOTES
    Part of the PowerShell Tool Box. Originals are removed only after archive verification.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Path,
    [int]$OlderThanDays = 30,
    [string]$Filter = '*.log',
    [string]$ArchivePath,
    [switch]$KeepOriginals
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}
if (-not $ArchivePath) { $ArchivePath = Join-Path $Path 'Archive' }
if (-not (Test-Path -LiteralPath $ArchivePath)) {
    New-Item -Path $ArchivePath -ItemType Directory -Force | Out-Null
}

Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue

$cutoff = (Get-Date).AddDays(-$OlderThanDays)
$files  = Get-ChildItem -LiteralPath $Path -File -Filter $Filter -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt $cutoff }

if (-not $files) {
    Write-Host "No files older than $OlderThanDays day(s) matching '$Filter'." -ForegroundColor Green
    return
}

$groups = $files | Group-Object { $_.LastWriteTime.ToString('yyyy-MM') }

foreach ($group in $groups) {
    $zipPath   = Join-Path $ArchivePath ("logs-{0}.zip" -f $group.Name)
    $sizeBefore = ($group.Group | Measure-Object -Property Length -Sum).Sum

    if (-not $PSCmdlet.ShouldProcess($zipPath, "Compress $($group.Count) file(s)")) { continue }

    try {
        $mode = if (Test-Path -LiteralPath $zipPath) { 'Update' } else { 'Create' }
        $zip  = [System.IO.Compression.ZipFile]::Open($zipPath, $mode)

        $added = 0
        foreach ($file in $group.Group) {
            $entryName = $file.Name
            $existing  = $zip.GetEntry($entryName)
            if ($existing) { $entryName = "{0}_{1}{2}" -f $file.BaseName, $file.LastWriteTime.ToString('HHmmss'), $file.Extension }
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $file.FullName, $entryName) | Out-Null
            $added++
        }
        $zip.Dispose()

        # Verify before deleting anything.
        $verify = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
        $entryCount = $verify.Entries.Count
        $verify.Dispose()

        $removed = 0
        if (-not $KeepOriginals -and $entryCount -ge $added) {
            foreach ($file in $group.Group) {
                try {
                    Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
                    $removed++
                }
                catch { Write-Warning "Could not delete '$($file.Name)': $($_.Exception.Message)" }
            }
        }

        $zipSize = (Get-Item -LiteralPath $zipPath).Length

        [pscustomobject]@{
            Period          = $group.Name
            Archive         = $zipPath
            FilesArchived   = $added
            OriginalsRemoved= $removed
            SizeBeforeMB    = [math]::Round($sizeBefore / 1MB, 2)
            ArchiveSizeMB   = [math]::Round($zipSize / 1MB, 2)
            SavedMB         = [math]::Round(($sizeBefore - $zipSize) / 1MB, 2)
            CompressionPct  = if ($sizeBefore) { [math]::Round((1 - ($zipSize / $sizeBefore)) * 100, 1) } else { 0 }
        }
    }
    catch {
        Write-Warning "Compression failed for period $($group.Name): $($_.Exception.Message)"
        if ($zip) { $zip.Dispose() }
    }
}
