<#
.SYNOPSIS
    Finds processes that are not responding or exceeding resource limits, and can end them.

.DESCRIPTION
    Identifies stuck applications by three signals: a not-responding window, sustained high
    CPU across two samples, or memory above a threshold. Protects critical system processes
    from being terminated regardless of what they are doing.

.PARAMETER ComputerName
    Computer to act on. Defaults to the local machine.

.PARAMETER MemoryThresholdMB
    Flag processes using more than this much memory. Default 2048.

.PARAMETER CpuThresholdPercent
    Flag processes sustaining more than this CPU percentage. Default 80.

.PARAMETER NotRespondingOnly
    Only consider processes with a hung window.

.PARAMETER Kill
    Terminate the processes found. Honours -WhatIf and -Confirm.

.PARAMETER ProcessName
    Restrict to these process names.

.EXAMPLE
    .\Stop-HungProcesses.ps1

.EXAMPLE
    .\Stop-HungProcesses.ps1 -NotRespondingOnly -Kill -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Terminating a process loses its unsaved work; run
    without -Kill first and check what you are about to end.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [int]$MemoryThresholdMB = 2048,
    [ValidateRange(1, 100)][int]$CpuThresholdPercent = 80,
    [switch]$NotRespondingOnly,
    [switch]$Kill,
    [string[]]$ProcessName
)

# Never terminate these; doing so bluescreens or logs the user out.
$protected = @(
    'System', 'Idle', 'Registry', 'smss', 'csrss', 'wininit', 'services'
    'lsass', 'winlogon', 'svchost', 'fontdrvhost', 'dwm', 'MemCompression'
    'SystemSettingsBroker', 'sihost', 'LsaIso', 'Secure System'
)

$isLocal = ($ComputerName -eq $env:COMPUTERNAME -or $ComputerName -eq 'localhost')

$procArgs = @{ ErrorAction = 'SilentlyContinue' }
if (-not $isLocal) { $procArgs.ComputerName = $ComputerName }
if ($ProcessName)  { $procArgs.Name = $ProcessName }

# Two samples so "high CPU" means sustained, not a momentary spike.
$cpuCount = try {
    $csArgs = @{ ClassName = 'Win32_ComputerSystem'; ErrorAction = 'Stop' }
    if (-not $isLocal) { $csArgs.ComputerName = $ComputerName }
    (Get-CimInstance @csArgs).NumberOfLogicalProcessors
} catch { 1 }

$firstSample = @{}
Get-Process @procArgs | ForEach-Object { $firstSample[$_.Id] = @{ Cpu = $_.CPU; Time = Get-Date } }

Write-Verbose 'Sampling CPU over 3 seconds...'
Start-Sleep -Seconds 3

foreach ($process in (Get-Process @procArgs)) {

    $prior = $firstSample[$process.Id]
    $cpuPercent = if ($prior -and $null -ne $process.CPU -and $null -ne $prior.Cpu) {
        $elapsed = ((Get-Date) - $prior.Time).TotalSeconds
        if ($elapsed -gt 0) { [math]::Round(((($process.CPU - $prior.Cpu) / $elapsed) / $cpuCount) * 100, 2) } else { 0 }
    } else { $null }

    $memoryMB = [math]::Round($process.WorkingSet64 / 1MB, 2)

    # Responding is only meaningful for processes with a main window.
    $hasWindow = $process.MainWindowHandle -ne 0
    $notResponding = $hasWindow -and -not $process.Responding

    $reasons = [System.Collections.Generic.List[string]]::new()
    if ($notResponding)                        { $reasons.Add('Not responding') }
    if ($memoryMB -gt $MemoryThresholdMB)      { $reasons.Add("Memory ${memoryMB} MB over threshold") }
    if ($cpuPercent -gt $CpuThresholdPercent)  { $reasons.Add("CPU ${cpuPercent}% over threshold") }

    if ($NotRespondingOnly -and -not $notResponding) { continue }
    if ($reasons.Count -eq 0) { continue }

    $isProtected = $protected -contains $process.ProcessName
    $action = 'Reported only'

    if ($Kill) {
        if ($isProtected) {
            $action = 'Skipped (protected system process)'
        }
        elseif ($PSCmdlet.ShouldProcess("$($process.ProcessName) (PID $($process.Id))", 'Stop process')) {
            try {
                if ($isLocal) { Stop-Process -Id $process.Id -Force -ErrorAction Stop }
                else {
                    # A $using: expression must be a plain variable, so capture the ID first.
                    $targetId = $process.Id
                    Invoke-Command -ComputerName $ComputerName -ScriptBlock {
                        Stop-Process -Id $using:targetId -Force -ErrorAction Stop
                    } -ErrorAction Stop
                }
                $action = 'Terminated'
            }
            catch { $action = "Terminate failed: $($_.Exception.Message)" }
        }
        else { $action = 'WhatIf' }
    }

    # These throw for protected processes; resolve them before building the row.
    $startTime    = try { $process.StartTime } catch { $null }
    $runtimeHours = if ($startTime) { [math]::Round(((Get-Date) - $startTime).TotalHours, 1) } else { $null }
    $processPath  = try { $process.Path } catch { $null }

    [pscustomobject]@{
        ComputerName  = $ComputerName
        ProcessName   = $process.ProcessName
        Id            = $process.Id
        Responding    = if ($hasWindow) { $process.Responding } else { 'N/A (no window)' }
        CpuPercent    = $cpuPercent
        MemoryMB      = $memoryMB
        Handles       = $process.HandleCount
        StartTime     = $startTime
        RuntimeHours  = $runtimeHours
        Protected     = $isProtected
        Reasons       = ($reasons -join '; ')
        Action        = $action
        Path          = $processPath
    }
}
