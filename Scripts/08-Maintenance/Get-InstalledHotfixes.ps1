<#
.SYNOPSIS
    Reports installed hotfixes and finds patch level gaps across a fleet.

.DESCRIPTION
    Lists installed updates per computer, and in comparison mode shows which KBs are present
    on some machines but missing on others. That difference is usually where your patching
    problem is: one machine that quietly stopped taking updates months ago.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER Since
    Only report hotfixes installed on or after this date.

.PARAMETER HotFixId
    Check for specific KB numbers, e.g. 'KB5001234'. Reports present or missing per machine.

.PARAMETER Compare
    Compare patch levels across all supplied computers and report the differences.

.EXAMPLE
    .\Get-InstalledHotfixes.ps1 -Since (Get-Date).AddDays(-60)

.EXAMPLE
    .\Get-InstalledHotfixes.ps1 -ComputerName SRV01,SRV02,SRV03 -Compare

.EXAMPLE
    .\Get-InstalledHotfixes.ps1 -ComputerName (Get-Content .\servers.txt) -HotFixId KB5001234

.NOTES
    Part of the PowerShell Tool Box. Get-HotFix reports Component Based Servicing updates;
    it does not list Store app or driver updates.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [datetime]$Since,
    [string[]]$HotFixId,
    [switch]$Compare
)

begin {
    $allHotfixes = [System.Collections.Generic.List[object]]::new()
    $reachable   = [System.Collections.Generic.List[string]]::new()
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $hotfixArgs = @{ ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $hotfixArgs.ComputerName = $computer
            }

            $hotfixes = Get-HotFix @hotfixArgs
            $reachable.Add($computer)

            foreach ($hotfix in $hotfixes) {
                if ($Since -and $hotfix.InstalledOn -and $hotfix.InstalledOn -lt $Since) { continue }

                $allHotfixes.Add([pscustomobject]@{
                    ComputerName = $computer
                    HotFixId     = $hotfix.HotFixID
                    Description  = $hotfix.Description
                    InstalledOn  = $hotfix.InstalledOn
                    InstalledBy  = $hotfix.InstalledBy
                    AgeDays      = if ($hotfix.InstalledOn) { [math]::Round(((Get-Date) - $hotfix.InstalledOn).TotalDays, 0) } else { $null }
                    Caption      = $hotfix.Caption
                })
            }
        }
        catch {
            Write-Warning "[$computer] Hotfix query failed: $($_.Exception.Message)"
        }
    }
}

end {
    # --- Specific KB check -----------------------------------------------------
    if ($HotFixId) {
        foreach ($computer in $reachable) {
            $installed = $allHotfixes | Where-Object ComputerName -eq $computer

            foreach ($kb in $HotFixId) {
                $normalised = if ($kb -match '^\d+$') { "KB$kb" } else { $kb }
                $found = $installed | Where-Object HotFixId -eq $normalised | Select-Object -First 1

                [pscustomobject]@{
                    ComputerName = $computer
                    HotFixId     = $normalised
                    Installed    = [bool]$found
                    InstalledOn  = $found.InstalledOn
                    Description  = $found.Description
                    Status       = if ($found) { 'Present' } else { 'MISSING' }
                }
            }
        }
        return
    }

    # --- Fleet comparison ------------------------------------------------------
    if ($Compare) {
        if ($reachable.Count -lt 2) {
            Write-Warning 'Comparison needs at least two reachable computers.'
            return
        }

        $byComputer = @{}
        foreach ($computer in $reachable) {
            $byComputer[$computer] = [System.Collections.Generic.HashSet[string]]::new(
                [string[]](($allHotfixes | Where-Object ComputerName -eq $computer).HotFixId)
            )
        }

        $everySeenKb = $allHotfixes.HotFixId | Sort-Object -Unique

        foreach ($kb in $everySeenKb) {
            $have = @($reachable | Where-Object { $byComputer[$_].Contains($kb) })
            $lack = @($reachable | Where-Object { -not $byComputer[$_].Contains($kb) })

            # Only interesting when it is inconsistent.
            if ($lack.Count -eq 0) { continue }

            $sample = $allHotfixes | Where-Object HotFixId -eq $kb | Select-Object -First 1

            [pscustomobject]@{
                HotFixId     = $kb
                Description  = $sample.Description
                InstalledOn  = $sample.InstalledOn
                PresentCount = $have.Count
                MissingCount = $lack.Count
                PresentOn    = ($have -join ', ')
                MissingFrom  = ($lack -join ', ')
            }
        }

        Write-Host "`nCompared $($reachable.Count) computer(s) across $($everySeenKb.Count) distinct hotfix(es)." -ForegroundColor Cyan
        return
    }

    # --- Plain listing ---------------------------------------------------------
    $allHotfixes | Sort-Object ComputerName, InstalledOn -Descending
}
