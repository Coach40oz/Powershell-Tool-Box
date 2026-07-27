<#
.SYNOPSIS
    Reports user profiles on a machine with their size, age and last use.

.DESCRIPTION
    Profiles are usually the biggest thing on a shared machine's disk. This script measures
    each one, shows when it was last used, breaks down where the space went, and flags
    profiles that are stale, corrupt, or orphaned from a deleted account.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER StaleAfterDays
    Flag profiles not used in this many days. Default 90.

.PARAMETER IncludeSizeBreakdown
    Also measure the big subfolders (Downloads, Documents, AppData, OneDrive). Slower.

.PARAMETER ExcludeSystem
    Skip the built-in system profiles. Default on.

.EXAMPLE
    .\Get-UserProfileReport.ps1 -IncludeSizeBreakdown

.EXAMPLE
    .\Get-UserProfileReport.ps1 -ComputerName SHARED01 | Sort-Object SizeGB -Descending

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. Measuring profile size walks the
    whole tree, so allow a few minutes per profile on a large one.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [int]$StaleAfterDays = 90,
    [switch]$IncludeSizeBreakdown,
    [bool]$ExcludeSystem = $true
)

begin {
    $measure = {
        param($StaleDays, $WithBreakdown, $SkipSystem)

        $systemSids = @('S-1-5-18', 'S-1-5-19', 'S-1-5-20')

        foreach ($userProfile in (Get-CimInstance -ClassName Win32_UserProfile -ErrorAction SilentlyContinue)) {
            if ($SkipSystem -and ($userProfile.Special -or $systemSids -contains $userProfile.SID)) { continue }

            $path = $userProfile.LocalPath
            $accountName = try {
                (New-Object System.Security.Principal.SecurityIdentifier($userProfile.SID)
                    ).Translate([System.Security.Principal.NTAccount]).Value
            }
            catch { $null }

            $sizeBytes = 0L
            $fileCount = 0
            if ($path -and (Test-Path -LiteralPath $path -ErrorAction SilentlyContinue)) {
                $stats = Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue |
                    Measure-Object -Property Length -Sum
                $sizeBytes = [long]($stats.Sum)
                $fileCount = $stats.Count
            }

            $lastUse = $userProfile.LastUseTime
            $daysSince = if ($lastUse) { [math]::Round(((Get-Date) - $lastUse).TotalDays, 0) } else { $null }

            $breakdown = $null
            if ($WithBreakdown -and $path -and (Test-Path -LiteralPath $path -ErrorAction SilentlyContinue)) {
                $parts = foreach ($sub in 'Downloads', 'Documents', 'Desktop', 'Pictures', 'Videos', 'AppData') {
                    $subPath = Join-Path $path $sub
                    if (Test-Path -LiteralPath $subPath -ErrorAction SilentlyContinue) {
                        $subSize = (Get-ChildItem -LiteralPath $subPath -Recurse -File -Force -ErrorAction SilentlyContinue |
                            Measure-Object -Property Length -Sum).Sum
                        if ($subSize -gt 0) { "{0}: {1} MB" -f $sub, [math]::Round($subSize / 1MB, 0) }
                    }
                }
                $breakdown = $parts -join '; '
            }

            $issues = [System.Collections.Generic.List[string]]::new()
            if (-not $accountName)                  { $issues.Add('Orphaned - the account no longer exists') }
            if ($daysSince -gt $StaleDays)          { $issues.Add("Not used for $daysSince days") }
            if ($userProfile.Status -band 1)            { $issues.Add('Temporary profile') }
            if ($userProfile.Status -band 8)            { $issues.Add('Corrupt profile') }
            if (-not (Test-Path -LiteralPath $path -ErrorAction SilentlyContinue)) {
                $issues.Add('Registry entry exists but the folder is missing')
            }

            [pscustomobject]@{
                ComputerName   = $env:COMPUTERNAME
                AccountName    = $accountName
                LocalPath      = $path
                SID            = $userProfile.SID
                SizeMB         = [math]::Round($sizeBytes / 1MB, 2)
                SizeGB         = [math]::Round($sizeBytes / 1GB, 3)
                FileCount      = $fileCount
                LastUseTime    = $lastUse
                DaysSinceUse   = $daysSince
                Loaded         = $userProfile.Loaded
                Roaming        = ($userProfile.RoamingConfigured -eq $true)
                Special        = $userProfile.Special
                StatusCode     = $userProfile.Status
                SizeBreakdown  = $breakdown
                Issues         = ($issues -join '; ')
                Stale          = ($daysSince -gt $StaleDays)
                SafeToRemove   = (-not $userProfile.Loaded -and ($daysSince -gt $StaleDays -or -not $accountName))
            }
        }
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $profiles = if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
                & $measure $StaleAfterDays $IncludeSizeBreakdown.IsPresent $ExcludeSystem
            }
            else {
                Invoke-Command -ComputerName $computer -ScriptBlock $measure `
                    -ArgumentList $StaleAfterDays, $IncludeSizeBreakdown.IsPresent, $ExcludeSystem -ErrorAction Stop
            }

            $profiles | Sort-Object SizeGB -Descending

            $totalGB = [math]::Round((($profiles | Measure-Object -Property SizeGB -Sum).Sum), 2)
            $reclaimable = [math]::Round((($profiles | Where-Object SafeToRemove | Measure-Object -Property SizeGB -Sum).Sum), 2)
            Write-Host ("[{0}] {1} profile(s), {2} GB total, {3} GB in profiles that look safe to remove." -f `
                $computer, @($profiles).Count, $totalGB, $reclaimable) -ForegroundColor Cyan
        }
        catch {
            Write-Warning "[$computer] Profile query failed: $($_.Exception.Message)"
        }
    }
}
