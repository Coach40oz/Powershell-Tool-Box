<#
.SYNOPSIS
    Samples CPU and memory usage over a period and reports averages and peaks.

.DESCRIPTION
    Takes repeated performance counter samples rather than a single instantaneous reading,
    so the numbers actually mean something. Optionally lists the top consuming processes
    from the final sample.

.PARAMETER ComputerName
    Computer to sample. Defaults to the local machine.

.PARAMETER SampleCount
    Number of samples to take. Default 10.

.PARAMETER IntervalSeconds
    Seconds between samples. Default 2.

.PARAMETER IncludeTopProcesses
    Also return the five heaviest processes by working set.

.EXAMPLE
    .\Get-CpuMemoryUsage.ps1 -SampleCount 30 -IntervalSeconds 1 -IncludeTopProcesses

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [ValidateRange(1, 3600)][int]$SampleCount = 10,
    [ValidateRange(1, 300)][int]$IntervalSeconds = 2,
    [switch]$IncludeTopProcesses
)

$counters = @(
    '\Processor(_Total)\% Processor Time'
    '\Memory\Available MBytes'
    '\Memory\% Committed Bytes In Use'
)

$counterArgs = @{
    Counter        = $counters
    SampleInterval = $IntervalSeconds
    MaxSamples     = $SampleCount
    ErrorAction    = 'Stop'
}
if ($ComputerName -ne $env:COMPUTERNAME -and $ComputerName -ne 'localhost') {
    $counterArgs.ComputerName = $ComputerName
}

Write-Verbose "Sampling $SampleCount times every $IntervalSeconds second(s)..."

try {
    $samples = Get-Counter @counterArgs
}
catch {
    throw "Performance counter collection failed on '$ComputerName': $($_.Exception.Message)"
}

$flat = $samples.CounterSamples
$cpu  = $flat | Where-Object Path -like '*% processor time*'   | Select-Object -ExpandProperty CookedValue
$free = $flat | Where-Object Path -like '*available mbytes*'   | Select-Object -ExpandProperty CookedValue
$comm = $flat | Where-Object Path -like '*committed bytes*'    | Select-Object -ExpandProperty CookedValue

$result = [pscustomobject]@{
    ComputerName      = $ComputerName
    SampleCount       = $SampleCount
    DurationSeconds   = $SampleCount * $IntervalSeconds
    CpuAveragePercent = [math]::Round(($cpu  | Measure-Object -Average).Average, 2)
    CpuPeakPercent    = [math]::Round(($cpu  | Measure-Object -Maximum).Maximum, 2)
    MemFreeAverageMB  = [math]::Round(($free | Measure-Object -Average).Average, 0)
    MemFreeLowestMB   = [math]::Round(($free | Measure-Object -Minimum).Minimum, 0)
    CommittedAvgPct   = [math]::Round(($comm | Measure-Object -Average).Average, 2)
    SampledOn         = Get-Date
}

if ($IncludeTopProcesses) {
    $procArgs = @{ ErrorAction = 'SilentlyContinue' }
    if ($counterArgs.ComputerName) { $procArgs.ComputerName = $ComputerName }
    $top = Get-Process @procArgs |
        Sort-Object WorkingSet64 -Descending |
        Select-Object -First 5 |
        ForEach-Object { '{0} ({1} MB)' -f $_.ProcessName, [math]::Round($_.WorkingSet64 / 1MB, 0) }
    $result | Add-Member -NotePropertyName TopProcesses -NotePropertyValue ($top -join ', ')
}

$result
