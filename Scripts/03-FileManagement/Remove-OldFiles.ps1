<#
.SYNOPSIS
    Applies a retention policy to a folder, deleting files older than a given age.

.DESCRIPTION
    The classic log-cleanup task. Deletes files past a retention threshold, optionally
    archiving them first, and can prune the empty folders left behind. Defaults to
    -WhatIf-friendly behaviour so you can preview before committing.

.PARAMETER Path
    Folder to clean.

.PARAMETER RetentionDays
    Delete files whose LastWriteTime is older than this many days.

.PARAMETER Filter
    File filter, e.g. '*.log'. Default '*'.

.PARAMETER ArchiveTo
    Move files here instead of deleting them.

.PARAMETER RemoveEmptyFolders
    Delete directories left empty after the cleanup.

.PARAMETER UseCreationTime
    Base the age on CreationTime rather than LastWriteTime.

.EXAMPLE
    .\Remove-OldFiles.ps1 -Path C:\Logs -RetentionDays 30 -Filter *.log -WhatIf

.EXAMPLE
    .\Remove-OldFiles.ps1 -Path D:\Exports -RetentionDays 90 -ArchiveTo \\nas\archive\exports

.NOTES
    Part of the PowerShell Tool Box. Ideal as a nightly scheduled task.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][ValidateRange(0, 36500)][int]$RetentionDays,
    [string]$Filter = '*',
    [string]$ArchiveTo,
    [switch]$RemoveEmptyFolders,
    [switch]$UseCreationTime
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}
if ($ArchiveTo -and -not (Test-Path -LiteralPath $ArchiveTo)) {
    New-Item -Path $ArchiveTo -ItemType Directory -Force | Out-Null
}

$cutoff = (Get-Date).AddDays(-$RetentionDays)
Write-Verbose "Cutoff date: $cutoff"

$candidates = Get-ChildItem -LiteralPath $Path -File -Filter $Filter -Recurse -Force -ErrorAction SilentlyContinue |
    Where-Object { $(if ($UseCreationTime) { $_.CreationTime } else { $_.LastWriteTime }) -lt $cutoff }

$totalBytes = 0L
$succeeded  = 0
$failed     = 0

foreach ($file in $candidates) {
    $verb = if ($ArchiveTo) { 'Archive' } else { 'Delete' }

    if ($PSCmdlet.ShouldProcess($file.FullName, $verb)) {
        try {
            if ($ArchiveTo) {
                $relative = $file.FullName.Substring((Resolve-Path -LiteralPath $Path).Path.TrimEnd('\', '/').Length).TrimStart('\', '/')
                $target   = Join-Path $ArchiveTo $relative
                $parent   = Split-Path -Path $target -Parent
                if (-not (Test-Path -LiteralPath $parent)) {
                    New-Item -Path $parent -ItemType Directory -Force | Out-Null
                }
                Move-Item -LiteralPath $file.FullName -Destination $target -Force -ErrorAction Stop
            }
            else {
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
            }
            $totalBytes += $file.Length
            $succeeded++
        }
        catch {
            Write-Warning "Failed on '$($file.FullName)': $($_.Exception.Message)"
            $failed++
        }
    }

    [pscustomobject]@{
        Name          = $file.Name
        SizeMB        = [math]::Round($file.Length / 1MB, 3)
        AgeDays       = [math]::Round(((Get-Date) - $(if ($UseCreationTime) { $file.CreationTime } else { $file.LastWriteTime })).TotalDays, 0)
        LastWriteTime = $file.LastWriteTime
        Action        = $verb
        FullName      = $file.FullName
    }
}

if ($RemoveEmptyFolders) {
    Get-ChildItem -LiteralPath $Path -Directory -Recurse -Force -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } -Descending |
        Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue) } |
        ForEach-Object {
            if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove empty folder')) {
                Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
            }
        }
}

Write-Host ("Processed {0} file(s): {1} succeeded, {2} failed, {3} MB reclaimed." -f `
    $candidates.Count, $succeeded, $failed, [math]::Round($totalBytes / 1MB, 2)) -ForegroundColor Green
