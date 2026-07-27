<#
.SYNOPSIS
    Reclaims disk space by clearing temp folders, caches and Windows update leftovers.

.DESCRIPTION
    Cleans a curated set of safe locations and reports how much space each one released.
    Supports -WhatIf so you can see the total before deleting anything. Files currently in
    use are skipped rather than causing the run to fail.

.PARAMETER IncludeUserProfiles
    Also clean the Temp and browser cache folders of every user profile, not just the
    account running the script. Requires elevation.

.PARAMETER OlderThanDays
    Only delete items last written more than this many days ago. Default 0 (everything).

.EXAMPLE
    .\Clear-TempFiles.ps1 -WhatIf

.EXAMPLE
    .\Clear-TempFiles.ps1 -IncludeUserProfiles -OlderThanDays 7

.NOTES
    Part of the PowerShell Tool Box. Run elevated for the system-level locations.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [switch]$IncludeUserProfiles,
    [int]$OlderThanDays = 0
)

$cutoff = (Get-Date).AddDays(-$OlderThanDays)

$targets = [System.Collections.Generic.List[object]]::new()
$targets.Add(@{ Name = 'User Temp';            Path = $env:TEMP })
$targets.Add(@{ Name = 'Windows Temp';         Path = "$env:SystemRoot\Temp" })
$targets.Add(@{ Name = 'Prefetch';             Path = "$env:SystemRoot\Prefetch" })
$targets.Add(@{ Name = 'Windows Update Cache'; Path = "$env:SystemRoot\SoftwareDistribution\Download" })
$targets.Add(@{ Name = 'CBS Logs';             Path = "$env:SystemRoot\Logs\CBS" })
$targets.Add(@{ Name = 'Error Reporting';      Path = "$env:ProgramData\Microsoft\Windows\WER\ReportQueue" })
$targets.Add(@{ Name = 'Delivery Optimization';Path = "$env:SystemRoot\SoftwareDistribution\DeliveryOptimization" })

if ($IncludeUserProfiles) {
    Get-ChildItem -Path "$env:SystemDrive\Users" -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notin 'Public', 'Default', 'All Users' } |
        ForEach-Object {
            $targets.Add(@{ Name = "$($_.Name) Temp";        Path = "$($_.FullName)\AppData\Local\Temp" })
            $targets.Add(@{ Name = "$($_.Name) IE Cache";    Path = "$($_.FullName)\AppData\Local\Microsoft\Windows\INetCache" })
            $targets.Add(@{ Name = "$($_.Name) Edge Cache";  Path = "$($_.FullName)\AppData\Local\Microsoft\Edge\User Data\Default\Cache" })
            $targets.Add(@{ Name = "$($_.Name) Chrome Cache";Path = "$($_.FullName)\AppData\Local\Google\Chrome\User Data\Default\Cache" })
            $targets.Add(@{ Name = "$($_.Name) CrashDumps";  Path = "$($_.FullName)\AppData\Local\CrashDumps" })
        }
}

$grandTotal = 0L

foreach ($target in $targets) {
    if (-not (Test-Path -LiteralPath $target.Path)) {
        Write-Verbose "Skipping missing path: $($target.Path)"
        continue
    }

    $items = Get-ChildItem -LiteralPath $target.Path -Recurse -Force -ErrorAction SilentlyContinue |
        Where-Object { -not $_.PSIsContainer -and $_.LastWriteTime -lt $cutoff }

    $sizeBefore = ($items | Measure-Object -Property Length -Sum).Sum
    if (-not $sizeBefore) { $sizeBefore = 0 }

    $deleted = 0
    $failed  = 0

    if ($PSCmdlet.ShouldProcess($target.Path, "Delete $($items.Count) file(s), $([math]::Round($sizeBefore/1MB,2)) MB")) {
        foreach ($item in $items) {
            try {
                Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop
                $deleted++
            }
            catch { $failed++ }
        }
        # Remove now-empty directories, deepest first.
        Get-ChildItem -LiteralPath $target.Path -Recurse -Force -Directory -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending |
            Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue) } |
            Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
    }

    $grandTotal += $sizeBefore

    [pscustomobject]@{
        Location      = $target.Name
        Path          = $target.Path
        FilesFound    = $items.Count
        FilesDeleted  = $deleted
        FilesLocked   = $failed
        ReclaimedMB   = [math]::Round($sizeBefore / 1MB, 2)
    }
}

Write-Host ("Total space identified: {0} MB ({1} GB)" -f `
    [math]::Round($grandTotal / 1MB, 2), [math]::Round($grandTotal / 1GB, 2)) -ForegroundColor Green
