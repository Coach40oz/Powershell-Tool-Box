<#
.SYNOPSIS
    Backs up a folder using Robocopy, with optional rotation of dated backup sets.

.DESCRIPTION
    Wraps Robocopy with sensible defaults (multi-threaded, retry limits, restartable mode)
    and translates its notoriously unhelpful exit codes into a readable result object.
    Optionally keeps a rolling set of dated backups and prunes the oldest.

.PARAMETER Source
    Folder to back up.

.PARAMETER Destination
    Backup root. A dated subfolder is created here unless -NoDateFolder is used.

.PARAMETER KeepVersions
    Number of dated backup folders to keep. Older ones are deleted. Default 0 (keep all).

.PARAMETER Mirror
    Mirror the source, deleting files in the destination that no longer exist in the source.

.PARAMETER ExcludeDirectory
    Directory names to skip, e.g. 'node_modules','.git'.

.PARAMETER NoDateFolder
    Copy straight into Destination rather than a timestamped subfolder.

.EXAMPLE
    .\Backup-Folder.ps1 -Source C:\Data -Destination E:\Backups -KeepVersions 7

.EXAMPLE
    .\Backup-Folder.ps1 -Source C:\Web -Destination \\nas\backup\web -Mirror -NoDateFolder

.NOTES
    Part of the PowerShell Tool Box. Robocopy ships with Windows; no install required.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Destination,
    [int]$KeepVersions = 0,
    [switch]$Mirror,
    [string[]]$ExcludeDirectory,
    [switch]$NoDateFolder
)

if (-not (Test-Path -LiteralPath $Source)) {
    throw "Source folder not found: $Source"
}

$stamp  = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$target = if ($NoDateFolder) { $Destination } else { Join-Path $Destination $stamp }
$logFile = Join-Path $env:TEMP "Backup-Folder-$stamp.log"

$roboArgs = @(
    $Source
    $target
    '/E'            # include empty subdirectories
    '/R:2'          # retry twice
    '/W:5'          # wait 5s between retries
    '/MT:16'        # 16 threads
    '/Z'            # restartable mode
    '/NP'           # no per-file progress spam
    '/NDL'          # no directory list
    "/LOG:$logFile"
    '/TEE'
)
if ($Mirror) { $roboArgs[2] = '/MIR' }
foreach ($dir in $ExcludeDirectory) { $roboArgs += @('/XD', $dir) }

if (-not $PSCmdlet.ShouldProcess($target, "Robocopy from $Source")) { return }

Write-Host "Backing up '$Source' -> '$target'" -ForegroundColor Cyan
$start = Get-Date
& robocopy.exe @roboArgs | Out-Null
$exitCode = $LASTEXITCODE
$duration = (Get-Date) - $start

# Robocopy exit codes are a bit field; anything below 8 is success.
$meaning = switch ($true) {
    ($exitCode -eq 0)  { 'No files copied - source and destination already in sync' }
    ($exitCode -eq 1)  { 'Files copied successfully' }
    ($exitCode -eq 2)  { 'Extra files or directories detected in destination' }
    ($exitCode -eq 3)  { 'Files copied, extra files detected' }
    ($exitCode -lt 8)  { 'Completed with minor notes (mismatches or extras)' }
    ($exitCode -eq 8)  { 'Some files or directories could not be copied' }
    ($exitCode -eq 16) { 'Fatal error - no files copied' }
    default            { "Completed with errors (code $exitCode)" }
}

$copiedSize = if (Test-Path -LiteralPath $target) {
    (Get-ChildItem -LiteralPath $target -Recurse -File -ErrorAction SilentlyContinue |
        Measure-Object -Property Length -Sum).Sum
} else { 0 }

# --- Rotation -----------------------------------------------------------------
$removed = @()
if ($KeepVersions -gt 0 -and -not $NoDateFolder) {
    $sets = Get-ChildItem -LiteralPath $Destination -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}_\d{6}$' } |
        Sort-Object Name -Descending

    if ($sets.Count -gt $KeepVersions) {
        foreach ($old in $sets | Select-Object -Skip $KeepVersions) {
            if ($PSCmdlet.ShouldProcess($old.FullName, 'Remove old backup set')) {
                Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction SilentlyContinue
                $removed += $old.Name
            }
        }
    }
}

[pscustomobject]@{
    Source          = $Source
    Destination     = $target
    ExitCode        = $exitCode
    Success         = ($exitCode -lt 8)
    Result          = $meaning
    SizeMB          = [math]::Round($copiedSize / 1MB, 2)
    DurationMinutes = [math]::Round($duration.TotalMinutes, 2)
    PrunedSets      = ($removed -join ', ')
    LogFile         = $logFile
    CompletedOn     = Get-Date
}
