<#
.SYNOPSIS
    Monitors a process's memory over time to detect a leak.

.DESCRIPTION
    Samples working set, private bytes, handles and threads at intervals, logs each reading
    and calculates the trend with a least-squares fit. A consistently positive slope over a
    long enough window is the evidence you need to raise a bug with a vendor.

.PARAMETER ProcessName
    Process name to watch, without the .exe.

.PARAMETER Id
    Specific process ID to watch instead of a name.

.PARAMETER IntervalSeconds
    Seconds between samples. Default 60.

.PARAMETER DurationMinutes
    How long to monitor. Default 60. Use 0 to run until stopped with Ctrl+C.

.PARAMETER LogPath
    CSV file to append readings to.

.PARAMETER AlertThresholdMB
    Raise a warning if memory grows by more than this much over the run.

.EXAMPLE
    .\Watch-ProcessMemory.ps1 -ProcessName w3wp -IntervalSeconds 30 -DurationMinutes 240

.EXAMPLE
    .\Watch-ProcessMemory.ps1 -Id 4242 -DurationMinutes 0

.NOTES
    Part of the PowerShell Tool Box. Intended for long observation windows; a few minutes
    of data will not distinguish a leak from normal warm-up.
#>
[CmdletBinding(DefaultParameterSetName = 'ByName')]
param(
    [Parameter(ParameterSetName = 'ByName', Mandatory, Position = 0)][string]$ProcessName,
    [Parameter(ParameterSetName = 'ById',   Mandatory)][int]$Id,
    [ValidateRange(1, 3600)][int]$IntervalSeconds = 60,
    [ValidateRange(0, 10080)][int]$DurationMinutes = 60,
    [string]$LogPath,
    [int]$AlertThresholdMB = 500
)

if (-not $LogPath) {
    $label = if ($PSCmdlet.ParameterSetName -eq 'ById') { "pid$Id" } else { $ProcessName }
    $LogPath = Join-Path $env:TEMP ("MemoryWatch-{0}-{1}.csv" -f $label, (Get-Date -Format 'yyyyMMdd-HHmmss'))
}

function Get-TargetProcess {
    if ($PSCmdlet.ParameterSetName -eq 'ById') {
        Get-Process -Id $Id -ErrorAction SilentlyContinue
    }
    else {
        Get-Process -Name $ProcessName -ErrorAction SilentlyContinue
    }
}

$initial = Get-TargetProcess
if (-not $initial) {
    throw "No matching process is running. Start it first, then run this script."
}

Write-Host "Watching $(@($initial).Count) process instance(s). Log: $LogPath" -ForegroundColor Cyan
if ($DurationMinutes -gt 0) { Write-Host "Duration: $DurationMinutes minute(s). Ctrl+C to stop early." -ForegroundColor DarkGray }
else { Write-Host 'Running until stopped with Ctrl+C.' -ForegroundColor DarkGray }

$samples  = [System.Collections.Generic.List[object]]::new()
$start    = Get-Date
$deadline = if ($DurationMinutes -gt 0) { $start.AddMinutes($DurationMinutes) } else { [datetime]::MaxValue }

while ((Get-Date) -lt $deadline) {
    $processes = Get-TargetProcess

    if (-not $processes) {
        Write-Warning "Process is no longer running (sample $($samples.Count + 1)). It may have crashed or been restarted."
        break
    }

    foreach ($process in $processes) {
        $reading = [pscustomobject]@{
            Timestamp       = Get-Date
            ElapsedMinutes  = [math]::Round(((Get-Date) - $start).TotalMinutes, 2)
            ProcessName     = $process.ProcessName
            Id              = $process.Id
            WorkingSetMB    = [math]::Round($process.WorkingSet64 / 1MB, 2)
            PrivateMemoryMB = [math]::Round($process.PrivateMemorySize64 / 1MB, 2)
            VirtualMemoryMB = [math]::Round($process.VirtualMemorySize64 / 1MB, 2)
            Handles         = $process.HandleCount
            Threads         = $process.Threads.Count
            CpuSeconds      = if ($process.CPU) { [math]::Round($process.CPU, 1) } else { $null }
        }

        $samples.Add($reading)
        $reading | Export-Csv -Path $LogPath -NoTypeInformation -Append
        $reading
    }

    Start-Sleep -Seconds $IntervalSeconds
}

# --- Trend analysis ------------------------------------------------------------
Write-Host "`nAnalysing $($samples.Count) sample(s)..." -ForegroundColor Cyan

foreach ($group in ($samples | Group-Object Id)) {
    $readings = $group.Group | Sort-Object Timestamp
    if ($readings.Count -lt 3) {
        Write-Warning "PID $($group.Name): too few samples for a trend."
        continue
    }

    $firstMb = $readings[0].PrivateMemoryMB
    $lastMb  = $readings[-1].PrivateMemoryMB
    $growth  = $lastMb - $firstMb
    $minutes = ($readings[-1].ElapsedMinutes - $readings[0].ElapsedMinutes)

    # Least-squares slope of memory against elapsed minutes.
    $n     = $readings.Count
    $sumX  = ($readings | Measure-Object -Property ElapsedMinutes  -Sum).Sum
    $sumY  = ($readings | Measure-Object -Property PrivateMemoryMB -Sum).Sum
    $sumXY = ($readings | ForEach-Object { $_.ElapsedMinutes * $_.PrivateMemoryMB } | Measure-Object -Sum).Sum
    $sumXX = ($readings | ForEach-Object { $_.ElapsedMinutes * $_.ElapsedMinutes  } | Measure-Object -Sum).Sum

    $denominator = ($n * $sumXX) - ($sumX * $sumX)
    $slope = if ($denominator -ne 0) { [math]::Round(((($n * $sumXY) - ($sumX * $sumY)) / $denominator), 4) } else { 0 }

    $verdict = if ($growth -gt $AlertThresholdMB) { 'LIKELY LEAK - growth exceeded the alert threshold' }
               elseif ($slope -gt 0.5)            { 'Growing steadily - keep watching' }
               elseif ($slope -gt 0)              { 'Slight upward trend - probably normal' }
               else                               { 'Stable or shrinking' }

    [pscustomobject]@{
        ProcessName        = $readings[0].ProcessName
        Id                 = $group.Name
        Samples            = $n
        DurationMinutes    = [math]::Round($minutes, 1)
        StartMemoryMB      = $firstMb
        EndMemoryMB        = $lastMb
        GrowthMB           = [math]::Round($growth, 2)
        GrowthMBPerHour    = [math]::Round($slope * 60, 2)
        PeakMemoryMB       = ($readings | Measure-Object -Property PrivateMemoryMB -Maximum).Maximum
        HandleGrowth       = $readings[-1].Handles - $readings[0].Handles
        ThreadGrowth       = $readings[-1].Threads - $readings[0].Threads
        Verdict            = $verdict
        LogPath            = $LogPath
    }
}
