<#
.SYNOPSIS
    Reports Microsoft Defender antivirus health, signature age and recent detections.

.DESCRIPTION
    Checks the things that actually determine whether Defender is protecting a machine:
    real-time protection state, signature age, last scan times, tamper protection, and any
    threats detected recently. Flags stale signatures and disabled protection features.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER MaxSignatureAgeDays
    Signature age above which the machine is flagged. Default 3.

.PARAMETER IncludeThreats
    Also list threat detections from the Defender history.

.PARAMETER ProblemsOnly
    Return only machines with a problem.

.EXAMPLE
    .\Get-DefenderStatus.ps1 -IncludeThreats

.EXAMPLE
    .\Get-DefenderStatus.ps1 -ComputerName (Get-Content .\pcs.txt) -ProblemsOnly

.NOTES
    Part of the PowerShell Tool Box. Requires the Defender module. Machines running a
    third-party AV will report Defender as disabled, which is expected.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [ValidateRange(1, 90)][int]$MaxSignatureAgeDays = 3,
    [switch]$IncludeThreats,
    [switch]$ProblemsOnly
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $isLocal = ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost')

            $status = if ($isLocal) { Get-MpComputerStatus -ErrorAction Stop }
                      else { Invoke-Command -ComputerName $computer -ScriptBlock { Get-MpComputerStatus } -ErrorAction Stop }

            $preference = try {
                if ($isLocal) { Get-MpPreference -ErrorAction Stop }
                else { Invoke-Command -ComputerName $computer -ScriptBlock { Get-MpPreference } -ErrorAction Stop }
            } catch { $null }

            $sigAge = if ($status.AntivirusSignatureLastUpdated) {
                [math]::Round(((Get-Date) - $status.AntivirusSignatureLastUpdated).TotalDays, 1)
            } else { $null }

            $problems = [System.Collections.Generic.List[string]]::new()
            if (-not $status.AntivirusEnabled)        { $problems.Add('Antivirus disabled') }
            if (-not $status.RealTimeProtectionEnabled){ $problems.Add('Real-time protection off') }
            if (-not $status.AntispywareEnabled)      { $problems.Add('Antispyware disabled') }
            if (-not $status.BehaviorMonitorEnabled)  { $problems.Add('Behaviour monitoring off') }
            if ($sigAge -gt $MaxSignatureAgeDays)     { $problems.Add("Signatures $sigAge days old") }
            if ($status.PSObject.Properties.Name -contains 'IsTamperProtected' -and -not $status.IsTamperProtected) {
                $problems.Add('Tamper protection off')
            }
            if ($preference -and $preference.DisableRealtimeMonitoring) { $problems.Add('Real-time monitoring disabled by policy') }
            if ($preference -and $preference.ExclusionPath.Count -gt 0) {
                $problems.Add("$($preference.ExclusionPath.Count) path exclusion(s) configured")
            }

            $result = [pscustomobject]@{
                ComputerName            = $computer
                RecordType              = 'Status'
                AntivirusEnabled        = $status.AntivirusEnabled
                RealTimeProtection      = $status.RealTimeProtectionEnabled
                AntispywareEnabled      = $status.AntispywareEnabled
                BehaviorMonitor         = $status.BehaviorMonitorEnabled
                TamperProtected         = $status.IsTamperProtected
                SignatureVersion        = $status.AntivirusSignatureVersion
                SignatureLastUpdated    = $status.AntivirusSignatureLastUpdated
                SignatureAgeDays        = $sigAge
                EngineVersion           = $status.AMEngineVersion
                LastQuickScan           = $status.QuickScanEndTime
                LastFullScan            = $status.FullScanEndTime
                ExclusionCount          = if ($preference) { $preference.ExclusionPath.Count } else { $null }
                Healthy                 = ($problems.Count -eq 0)
                Problems                = ($problems -join '; ')
                CheckedOn               = Get-Date
            }

            if (-not ($ProblemsOnly -and $result.Healthy)) { $result }

            # --- Threat history ---
            if ($IncludeThreats) {
                $threats = try {
                    if ($isLocal) { Get-MpThreatDetection -ErrorAction Stop }
                    else { Invoke-Command -ComputerName $computer -ScriptBlock { Get-MpThreatDetection } -ErrorAction Stop }
                } catch { @() }

                foreach ($threat in $threats) {
                    $threatInfo = try {
                        if ($isLocal) { Get-MpThreat -ThreatID $threat.ThreatID -ErrorAction Stop }
                        else { $null }
                    } catch { $null }

                    [pscustomobject]@{
                        ComputerName         = $computer
                        RecordType           = 'Threat'
                        ThreatName           = $threatInfo.ThreatName
                        SeverityId           = $threatInfo.SeverityID
                        DetectionTime        = $threat.InitialDetectionTime
                        LastThreatStatusTime = $threat.LastThreatStatusChangeTime
                        Resources            = ($threat.Resources -join '; ')
                        CleaningActionId     = $threat.CleaningActionID
                        ProcessName          = $threat.ProcessName
                        DomainUser           = $threat.DomainUser
                        Healthy              = $null
                        Problems             = 'Threat detected'
                    }
                }
            }
        }
        catch {
            Write-Warning "[$computer] Defender query failed: $($_.Exception.Message)"
        }
    }
}
