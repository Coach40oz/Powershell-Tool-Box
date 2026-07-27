<#
.SYNOPSIS
    Runs a consolidated health check across many computers and scores each one.

.DESCRIPTION
    The morning-check script: for each machine, verifies reachability, uptime, disk space,
    memory pressure, stopped automatic services, pending reboot, recent critical events and
    antivirus state, then produces one row per computer with an overall verdict.

.PARAMETER ComputerName
    Computers to check. Defaults to the local machine.

.PARAMETER DiskThresholdPercent
    Free space percentage below which disk is a problem. Default 15.

.PARAMETER MemoryThresholdPercent
    Memory used percentage above which memory is a problem. Default 90.

.PARAMETER UptimeThresholdDays
    Uptime above which the machine is flagged as needing a reboot. Default 30.

.PARAMETER ProblemsOnly
    Only return machines with at least one problem.

.EXAMPLE
    .\Test-RemoteComputerHealth.ps1 -ComputerName (Get-Content .\servers.txt)

.EXAMPLE
    .\Test-RemoteComputerHealth.ps1 -ComputerName (Get-Content .\servers.txt) -ProblemsOnly |
        Format-Table ComputerName, Verdict, Problems -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Requires WinRM and administrative access to targets.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [int]$DiskThresholdPercent = 15,
    [int]$MemoryThresholdPercent = 90,
    [int]$UptimeThresholdDays = 30,
    [switch]$ProblemsOnly
)

begin {
    $healthCheck = {
        param($DiskThreshold, $MemoryThreshold, $UptimeThreshold)

        $problems = [System.Collections.Generic.List[string]]::new()

        # --- Uptime ---
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
        $uptimeDays = if ($os) { [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1) } else { $null }
        if ($uptimeDays -gt $UptimeThreshold) { $problems.Add("Up for $uptimeDays days") }

        # --- Memory ---
        $memoryUsedPct = if ($os -and $os.TotalVisibleMemorySize) {
            [math]::Round((($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / $os.TotalVisibleMemorySize) * 100, 1)
        } else { $null }
        if ($memoryUsedPct -gt $MemoryThreshold) { $problems.Add("Memory at $memoryUsedPct%") }

        # --- Disks ---
        $lowDisks = [System.Collections.Generic.List[string]]::new()
        $minFreePct = 100
        foreach ($disk in (Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue)) {
            if (-not $disk.Size) { continue }
            $freePct = [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 1)
            if ($freePct -lt $minFreePct) { $minFreePct = $freePct }
            if ($freePct -lt $DiskThreshold) {
                $lowDisks.Add("$($disk.DeviceID) $freePct% free")
            }
        }
        if ($lowDisks.Count) { $problems.Add("Low disk: $($lowDisks -join ', ')") }

        # --- Stopped automatic services ---
        $knownIdle = @('gupdate', 'gupdatem', 'RemoteRegistry', 'sppsvc', 'MapsBroker',
                       'edgeupdate', 'edgeupdatem', 'dbupdate', 'CDPUserSvc', 'WbioSrvc')
        $stopped = Get-CimInstance -ClassName Win32_Service -Filter "StartMode='Auto' AND State!='Running'" -ErrorAction SilentlyContinue |
            Where-Object { $knownIdle -notcontains $_.Name -and -not $_.DelayedAutoStart }
        if ($stopped) { $problems.Add("$(@($stopped).Count) auto service(s) stopped") }

        # --- Pending reboot ---
        $rebootPending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
                         (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        if ($rebootPending) { $problems.Add('Reboot pending') }

        # --- Recent critical events ---
        $criticalCount = 0
        try {
            $criticalCount = @(Get-WinEvent -FilterHashtable @{
                LogName = 'System'; Level = 1, 2; StartTime = (Get-Date).AddHours(-24)
            } -MaxEvents 200 -ErrorAction Stop).Count
        }
        catch { }
        if ($criticalCount -gt 20) { $problems.Add("$criticalCount system errors in 24h") }

        # --- Antivirus ---
        $avHealthy = $null
        try {
            $defender = Get-MpComputerStatus -ErrorAction Stop
            $sigAgeDays = if ($defender.AntivirusSignatureLastUpdated) {
                [math]::Round(((Get-Date) - $defender.AntivirusSignatureLastUpdated).TotalDays, 1)
            } else { $null }
            $avHealthy = ($defender.AntivirusEnabled -and $defender.RealTimeProtectionEnabled -and $sigAgeDays -lt 7)
            if (-not $defender.RealTimeProtectionEnabled) { $problems.Add('Real-time protection off') }
            elseif ($sigAgeDays -gt 7) { $problems.Add("AV signatures $sigAgeDays days old") }
        }
        catch { }

        [pscustomobject]@{
            ComputerName        = $env:COMPUTERNAME
            OperatingSystem     = $os.Caption
            UptimeDays          = $uptimeDays
            MemoryUsedPercent   = $memoryUsedPct
            MemoryFreeGB        = if ($os) { [math]::Round($os.FreePhysicalMemory / 1MB, 2) } else { $null }
            LowestDiskFreePct   = if ($minFreePct -eq 100) { $null } else { $minFreePct }
            LowDisks            = ($lowDisks -join '; ')
            StoppedServices     = @($stopped).Count
            StoppedServiceNames = (($stopped | Select-Object -First 5).Name -join ', ')
            RebootPending       = $rebootPending
            CriticalEvents24h   = $criticalCount
            AntivirusHealthy    = $avHealthy
            ProblemCount        = $problems.Count
            Problems            = ($problems -join ' | ')
        }
    }
}

process {
    foreach ($computer in $ComputerName) {
        $start = Get-Date

        # Reachability first, so an unreachable host does not stall on a remoting timeout.
        $isLocal = ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost')
        if (-not $isLocal) {
            if (-not (Test-Connection -ComputerName $computer -Count 2 -Quiet -ErrorAction SilentlyContinue)) {
                [pscustomobject]@{
                    ComputerName = $computer; Online = $false; Verdict = 'UNREACHABLE'
                    ProblemCount = 1; Problems = 'Host did not respond'
                    UptimeDays = $null; MemoryUsedPercent = $null; LowestDiskFreePct = $null
                    StoppedServices = $null; RebootPending = $null; CriticalEvents24h = $null
                    AntivirusHealthy = $null; CheckDurationSec = [math]::Round(((Get-Date) - $start).TotalSeconds, 1)
                    CheckedOn = Get-Date
                }
                continue
            }
        }

        try {
            $health = if ($isLocal) {
                & $healthCheck $DiskThresholdPercent $MemoryThresholdPercent $UptimeThresholdDays
            }
            else {
                Invoke-Command -ComputerName $computer -ScriptBlock $healthCheck `
                    -ArgumentList $DiskThresholdPercent, $MemoryThresholdPercent, $UptimeThresholdDays -ErrorAction Stop
            }

            $verdict = switch ($health.ProblemCount) {
                0       { 'HEALTHY' }
                1       { 'MINOR' }
                2       { 'WARNING' }
                default { 'CRITICAL' }
            }

            if ($ProblemsOnly -and $health.ProblemCount -eq 0) { continue }

            [pscustomobject]@{
                ComputerName      = $computer
                Online            = $true
                Verdict           = $verdict
                ProblemCount      = $health.ProblemCount
                Problems          = $health.Problems
                OperatingSystem   = $health.OperatingSystem
                UptimeDays        = $health.UptimeDays
                MemoryUsedPercent = $health.MemoryUsedPercent
                MemoryFreeGB      = $health.MemoryFreeGB
                LowestDiskFreePct = $health.LowestDiskFreePct
                LowDisks          = $health.LowDisks
                StoppedServices   = $health.StoppedServices
                StoppedServiceNames = $health.StoppedServiceNames
                RebootPending     = $health.RebootPending
                CriticalEvents24h = $health.CriticalEvents24h
                AntivirusHealthy  = $health.AntivirusHealthy
                CheckDurationSec  = [math]::Round(((Get-Date) - $start).TotalSeconds, 1)
                CheckedOn         = Get-Date
            }
        }
        catch {
            Write-Warning "[$computer] Health check failed: $($_.Exception.Message)"
            [pscustomobject]@{
                ComputerName = $computer; Online = $true; Verdict = 'CHECK FAILED'
                ProblemCount = 1; Problems = $_.Exception.Message
                CheckDurationSec = [math]::Round(((Get-Date) - $start).TotalSeconds, 1)
                CheckedOn = Get-Date
            }
        }
    }
}
