<#
.SYNOPSIS
    Registers any toolbox script as a scheduled task with sensible defaults.

.DESCRIPTION
    Turning a script into a reliable scheduled task involves more settings than most people
    remember: run-as account, highest privileges, wake behaviour, missed-run catch-up,
    execution time limit and restart-on-failure. This wraps all of it, and points the task
    at a logging wrapper so you can see what happened on the runs you were not watching.

.PARAMETER ScriptPath
    Script the task should run.

.PARAMETER TaskName
    Name for the task. Defaults to the script's base name.

.PARAMETER Schedule
    Daily, Weekly, Hourly, AtStartup, AtLogon or Once.

.PARAMETER At
    Time of day for Daily/Weekly/Once schedules. Default 03:00.

.PARAMETER DaysOfWeek
    Days for a weekly schedule. Default Monday.

.PARAMETER IntervalHours
    Interval for an hourly schedule. Default 1.

.PARAMETER Argument
    Arguments passed to the script.

.PARAMETER RunAsUser
    Account to run as. Default SYSTEM.

.PARAMETER Credential
    Credentials when running as a named account.

.PARAMETER TaskPath
    Folder in Task Scheduler. Default '\PowerShell Tool Box\'.

.PARAMETER LogDirectory
    Where run transcripts are written. Default C:\ProgramData\PSToolBox\Logs.

.PARAMETER TimeLimitHours
    Kill the task if it runs longer than this. Default 2.

.EXAMPLE
    .\Register-MaintenanceTask.ps1 -ScriptPath C:\Scripts\Clear-TempFiles.ps1 -Schedule Daily -At 02:00

.EXAMPLE
    .\Register-MaintenanceTask.ps1 -ScriptPath C:\Scripts\Test-RemoteComputerHealth.ps1 `
        -Schedule Hourly -IntervalHours 4 -Argument '-ProblemsOnly'

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. Running as SYSTEM means the task
    has no network identity for mapped drives or shares - use a service account for those.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$ScriptPath,
    [string]$TaskName,
    [Parameter(Mandatory)][ValidateSet('Daily', 'Weekly', 'Hourly', 'AtStartup', 'AtLogon', 'Once')]
    [string]$Schedule,
    [datetime]$At = (Get-Date).Date.AddHours(3),
    [string[]]$DaysOfWeek = @('Monday'),
    [ValidateRange(1, 23)][int]$IntervalHours = 1,
    [string]$Argument,
    [string]$RunAsUser = 'SYSTEM',
    [System.Management.Automation.PSCredential]$Credential,
    [string]$TaskPath = '\PowerShell Tool Box\',
    [string]$LogDirectory = 'C:\ProgramData\PSToolBox\Logs',
    [ValidateRange(1, 72)][int]$TimeLimitHours = 2
)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'Registering a scheduled task requires an elevated PowerShell session.'
}

if (-not (Test-Path -LiteralPath $ScriptPath)) {
    throw "Script not found: $ScriptPath"
}
$ScriptPath = (Resolve-Path -LiteralPath $ScriptPath).Path

if (-not $TaskName) {
    $TaskName = [System.IO.Path]::GetFileNameWithoutExtension($ScriptPath)
}
if (-not (Test-Path -LiteralPath $LogDirectory)) {
    New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null
}

# --- Action --------------------------------------------------------------------
# Wrap the call in a transcript so every run leaves evidence.
$logFile = Join-Path $LogDirectory "$TaskName.log"
$inner   = "& '$ScriptPath'"
if ($Argument) { $inner += " $Argument" }

$command = "try { Start-Transcript -Path '$logFile' -Append -ErrorAction SilentlyContinue | Out-Null; " +
           "$inner } finally { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null }"

$encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))

$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"

# --- Trigger -------------------------------------------------------------------
$trigger = switch ($Schedule) {
    'Daily'     { New-ScheduledTaskTrigger -Daily -At $At }
    'Weekly'    { New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DaysOfWeek -At $At }
    'Once'      { New-ScheduledTaskTrigger -Once -At $At }
    'AtStartup' { New-ScheduledTaskTrigger -AtStartup }
    'AtLogon'   { New-ScheduledTaskTrigger -AtLogOn }
    'Hourly'    {
        $t = New-ScheduledTaskTrigger -Once -At $At
        $t.Repetition.Interval = "PT${IntervalHours}H"
        $t.Repetition.Duration = 'P365D'
        $t
    }
}

# --- Principal -----------------------------------------------------------------
$principal = if ($RunAsUser -eq 'SYSTEM') {
    New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
}
elseif ($Credential) {
    New-ScheduledTaskPrincipal -UserId $Credential.UserName -LogonType Password -RunLevel Highest
}
else {
    New-ScheduledTaskPrincipal -UserId $RunAsUser -LogonType S4U -RunLevel Highest
}

# --- Settings ------------------------------------------------------------------
$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -RunOnlyIfNetworkAvailable:$false `
    -ExecutionTimeLimit (New-TimeSpan -Hours $TimeLimitHours) `
    -RestartCount 2 `
    -RestartInterval (New-TimeSpan -Minutes 5) `
    -MultipleInstances IgnoreNew

# --- Register ------------------------------------------------------------------
$description = "PowerShell Tool Box: runs $([System.IO.Path]::GetFileName($ScriptPath)). " +
               "Registered $(Get-Date -Format 'yyyy-MM-dd') by $env:USERNAME. Log: $logFile"

$existing = Get-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath -ErrorAction SilentlyContinue
if ($existing) {
    Write-Warning "A task named '$TaskName' already exists at '$TaskPath' and will be replaced."
}

if (-not $PSCmdlet.ShouldProcess("$TaskPath$TaskName", "Register scheduled task ($Schedule)")) {
    return
}

try {
    $registerArgs = @{
        TaskName    = $TaskName
        TaskPath    = $TaskPath
        Action      = $action
        Trigger     = $trigger
        Principal   = $principal
        Settings    = $settings
        Description = $description
        Force       = $true
        ErrorAction = 'Stop'
    }
    if ($Credential -and $RunAsUser -ne 'SYSTEM') {
        $registerArgs.Remove('Principal')
        $registerArgs.User     = $Credential.UserName
        $registerArgs.Password = $Credential.GetNetworkCredential().Password
        $registerArgs.RunLevel = 'Highest'
    }

    $task = Register-ScheduledTask @registerArgs
    Write-Host "Registered scheduled task: $TaskPath$TaskName" -ForegroundColor Green
}
catch {
    throw "Task registration failed: $($_.Exception.Message)"
}

$info = Get-ScheduledTaskInfo -TaskName $TaskName -TaskPath $TaskPath -ErrorAction SilentlyContinue

[pscustomobject]@{
    TaskName      = $TaskName
    TaskPath      = $TaskPath
    ScriptPath    = $ScriptPath
    Arguments     = $Argument
    Schedule      = $Schedule
    NextRunTime   = $info.NextRunTime
    RunAsUser     = if ($Credential) { $Credential.UserName } else { $RunAsUser }
    LogFile       = $logFile
    TimeLimitHours= $TimeLimitHours
    State         = $task.State
    Replaced      = [bool]$existing
    RegisteredOn  = Get-Date
}

Write-Host "Run it now with: Start-ScheduledTask -TaskName '$TaskName' -TaskPath '$TaskPath'" -ForegroundColor Cyan
Write-Host "Transcripts will be written to: $logFile" -ForegroundColor Cyan
