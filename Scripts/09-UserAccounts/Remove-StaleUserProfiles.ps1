<#
.SYNOPSIS
    Removes unused local user profiles to reclaim disk space.

.DESCRIPTION
    Deletes profiles that have not been used within a retention window, using the CIM
    profile object so the registry entry goes with the folder. Refuses to touch loaded
    profiles, system profiles, and any account you protect by name, and always reports
    what it would remove before removing it.

.PARAMETER ComputerName
    Computers to clean. Defaults to the local machine.

.PARAMETER OlderThanDays
    Remove profiles unused for longer than this. Default 90.

.PARAMETER ExcludeUser
    Account names to keep regardless of age.

.PARAMETER IncludeOrphaned
    Also remove profiles whose account no longer resolves to a name.

.PARAMETER MinimumSizeMB
    Only remove profiles at least this large, so you do not churn through trivial ones.

.EXAMPLE
    .\Remove-StaleUserProfiles.ps1 -OlderThanDays 180 -WhatIf

.EXAMPLE
    .\Remove-StaleUserProfiles.ps1 -OlderThanDays 90 -ExcludeUser admin,svc_backup -Confirm:$false

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. Profile deletion is permanent and
    takes the user's local documents with it - confirm your redirected folders or backups
    are in place before running this without -WhatIf.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [ValidateRange(1, 3650)][int]$OlderThanDays = 90,
    [string[]]$ExcludeUser,
    [switch]$IncludeOrphaned,
    [int]$MinimumSizeMB = 0
)

begin {
    # Never remove these, whatever the age.
    $alwaysProtect = @('Administrator', 'Public', 'Default', 'DefaultAppPool', 'systemprofile', 'LocalService', 'NetworkService')
}

process {
    foreach ($computer in $ComputerName) {
        $isLocal = ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost')

        $cimArgs = @{ ClassName = 'Win32_UserProfile'; ErrorAction = 'Stop' }
        if (-not $isLocal) { $cimArgs.ComputerName = $computer }

        try {
            $profiles = Get-CimInstance @cimArgs
        }
        catch {
            Write-Warning "[$computer] Could not enumerate profiles: $($_.Exception.Message)"
            continue
        }

        $cutoff = (Get-Date).AddDays(-$OlderThanDays)
        $reclaimed = 0L

        foreach ($userProfile in $profiles) {
            $path = $userProfile.LocalPath
            $folderName = if ($path) { Split-Path -Path $path -Leaf } else { $null }

            $accountName = try {
                (New-Object System.Security.Principal.SecurityIdentifier($userProfile.SID)
                    ).Translate([System.Security.Principal.NTAccount]).Value
            }
            catch { $null }

            $shortName = if ($accountName) { ($accountName -split '\\')[-1] } else { $folderName }

            # --- Exclusions ---
            $skipReason = $null
            if ($userProfile.Special)                            { $skipReason = 'System profile' }
            elseif ($userProfile.Loaded)                          { $skipReason = 'Profile is currently loaded' }
            elseif ($alwaysProtect -contains $shortName)      { $skipReason = 'Protected account' }
            elseif ($ExcludeUser -contains $shortName)        { $skipReason = 'Excluded by -ExcludeUser' }
            elseif (-not $accountName -and -not $IncludeOrphaned) { $skipReason = 'Orphaned (use -IncludeOrphaned to remove)' }
            elseif ($userProfile.LastUseTime -and $userProfile.LastUseTime -ge $cutoff) {
                $skipReason = "Used within the last $OlderThanDays days"
            }

            # --- Size ---
            $sizeBytes = 0L
            if (-not $skipReason -and $isLocal -and $path -and (Test-Path -LiteralPath $path -ErrorAction SilentlyContinue)) {
                $sizeBytes = [long]((Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue |
                    Measure-Object -Property Length -Sum).Sum)

                if ($MinimumSizeMB -gt 0 -and ($sizeBytes / 1MB) -lt $MinimumSizeMB) {
                    $skipReason = "Smaller than the ${MinimumSizeMB} MB floor"
                }
            }

            $daysSince = if ($userProfile.LastUseTime) {
                [math]::Round(((Get-Date) - $userProfile.LastUseTime).TotalDays, 0)
            } else { $null }

            if ($skipReason) {
                Write-Verbose "[$computer] Skipping '$shortName': $skipReason"
                [pscustomobject]@{
                    ComputerName = $computer; AccountName = $shortName; LocalPath = $path
                    SizeMB = [math]::Round($sizeBytes / 1MB, 2); LastUseTime = $userProfile.LastUseTime
                    DaysSinceUse = $daysSince; Action = 'Skipped'; Reason = $skipReason
                }
                continue
            }

            # --- Remove ---
            $action = 'Removed'
            $reason = "Unused for $daysSince days"

            if ($PSCmdlet.ShouldProcess("$computer\$shortName ($path)", "Delete profile ($([math]::Round($sizeBytes/1MB,0)) MB)")) {
                try {
                    Remove-CimInstance -InputObject $userProfile -ErrorAction Stop
                    $reclaimed += $sizeBytes
                    Write-Host "[$computer] Removed profile '$shortName' ($([math]::Round($sizeBytes/1MB,0)) MB)." -ForegroundColor Green
                }
                catch {
                    $action = 'Failed'
                    $reason = $_.Exception.Message
                    Write-Warning "[$computer] Could not remove '$shortName': $($_.Exception.Message)"
                }
            }
            else {
                $action = 'WhatIf'
            }

            [pscustomobject]@{
                ComputerName = $computer
                AccountName  = $shortName
                LocalPath    = $path
                SizeMB       = [math]::Round($sizeBytes / 1MB, 2)
                LastUseTime  = $userProfile.LastUseTime
                DaysSinceUse = $daysSince
                Action       = $action
                Reason       = $reason
            }
        }

        if ($reclaimed -gt 0) {
            Write-Host ("[{0}] Reclaimed {1} GB." -f $computer, [math]::Round($reclaimed / 1GB, 2)) -ForegroundColor Cyan
        }
    }
}
