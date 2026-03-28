<#
.SYNOPSIS
    Creates a Windows Scheduled Task from simple parameters.
.DESCRIPTION
    Wraps the scheduled task cmdlets into a single easy-to-use script for new techs.
.PARAMETER TaskName
    Name for the scheduled task.
.PARAMETER ScriptPath
    Path to the PowerShell script to run.
.PARAMETER TriggerTime
    Time of day to run (e.g., "08:00AM"). Default "06:00AM".
.PARAMETER RepeatDaily
    If set, the task runs daily.
.EXAMPLE
    .\26-New-ScheduledTaskWrapper.ps1 -TaskName "DailyCleanup" -ScriptPath "C:\Scripts\cleanup.ps1" -RepeatDaily
#>

param(
    [Parameter(Mandatory)]
    [string]$TaskName,

    [Parameter(Mandatory)]
    [string]$ScriptPath,

    [string]$TriggerTime = "06:00AM",
    [switch]$RepeatDaily
)

if (-not (Test-Path $ScriptPath)) {
    Write-Error "Script not found: $ScriptPath"
    return
}

$action = New-ScheduledTaskAction -Execute "PowerShell.exe" `
    -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`""

$triggerParams = @{ At = $TriggerTime }
if ($RepeatDaily) { $triggerParams.Daily = $true }

$trigger = New-ScheduledTaskTrigger @triggerParams
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopOnIdleEnd

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Settings $settings -Description "Auto-created by PowerShell Tool Box" -Force

Write-Host "Scheduled task '$TaskName' created successfully." -ForegroundColor Green
