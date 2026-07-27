<#
.SYNOPSIS
    Reports scheduled tasks with their triggers, actions, run-as account and last result.

.DESCRIPTION
    Flattens the scheduled task object model into something you can read and export, and
    surfaces the two things that matter most: tasks that are failing, and tasks whose
    configuration looks suspicious (running from a temp path, or hidden).

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER TaskPath
    Restrict to a task folder, e.g. '\Microsoft\Windows\'. Default all.

.PARAMETER FailedOnly
    Only report tasks whose last run result was not success.

.PARAMETER ExcludeMicrosoft
    Skip the built-in Microsoft tasks, which are most of the noise.

.EXAMPLE
    .\Get-ScheduledTaskReport.ps1 -ExcludeMicrosoft

.EXAMPLE
    .\Get-ScheduledTaskReport.ps1 -FailedOnly | Format-Table TaskName, LastRunTime, LastResultText

.NOTES
    Part of the PowerShell Tool Box. Requires the ScheduledTasks module (Windows 8/2012+).
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [string]$TaskPath,
    [switch]$FailedOnly,
    [switch]$ExcludeMicrosoft
)

begin {
    $resultCodes = @{
        0          = 'Success'
        1          = 'Incorrect function called'
        2          = 'File not found'
        10         = 'Environment incorrect'
        267008     = 'Task is ready to run'
        267009     = 'Task is currently running'
        267010     = 'Task disabled'
        267011     = 'Task has not yet run'
        267012     = 'No more runs scheduled'
        267014     = 'Task terminated by user'
        2147750687 = 'An instance is already running'
        2147942401 = 'Access denied or file not found'
        2147943645 = 'Service not available (machine may have been off)'
        3221225786 = 'Terminated by Ctrl+C'
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimSession = $null
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimSession = New-CimSession -ComputerName $computer -ErrorAction Stop
            }

            $taskArgs = @{ ErrorAction = 'Stop' }
            if ($cimSession) { $taskArgs.CimSession = $cimSession }
            if ($TaskPath)   { $taskArgs.TaskPath   = $TaskPath }

            $tasks = Get-ScheduledTask @taskArgs
        }
        catch {
            Write-Warning "[$computer] Scheduled task query failed: $($_.Exception.Message)"
            continue
        }

        foreach ($task in $tasks) {
            if ($ExcludeMicrosoft -and $task.TaskPath -like '\Microsoft\*') { continue }

            $info = try {
                $infoArgs = @{ TaskName = $task.TaskName; TaskPath = $task.TaskPath; ErrorAction = 'Stop' }
                if ($cimSession) { $infoArgs.CimSession = $cimSession }
                Get-ScheduledTaskInfo @infoArgs
            } catch { $null }

            $resultCode = $info.LastTaskResult
            $resultText = if ($null -ne $resultCode -and $resultCodes.ContainsKey([int64]$resultCode)) {
                $resultCodes[[int64]$resultCode]
            } elseif ($null -ne $resultCode) {
                "Code 0x{0:X}" -f $resultCode
            } else { $null }

            $succeeded = ($resultCode -eq 0 -or $resultCode -in 267008, 267009, 267011, 267012)
            if ($FailedOnly -and $succeeded) { continue }

            $actions = ($task.Actions | ForEach-Object {
                if ($_.Execute) { "$($_.Execute) $($_.Arguments)".Trim() }
                elseif ($_.ClassId) { "COM handler $($_.ClassId)" }
            }) -join ' | '

            $triggers = ($task.Triggers | ForEach-Object {
                $type = $_.CimClass.CimClassName -replace 'MSFT_Task', '' -replace 'Trigger', ''
                if ($_.StartBoundary) { "$type at $($_.StartBoundary)" } else { $type }
            }) -join ' | '

            $suspicious = $actions -match '\\Temp\\|\\AppData\\|powershell.*-enc|-w hidden|frombase64string'

            [pscustomobject]@{
                ComputerName    = $computer
                TaskName        = $task.TaskName
                TaskPath        = $task.TaskPath
                State           = $task.State
                Enabled         = ($task.State -ne 'Disabled')
                Author          = $task.Author
                RunAsUser       = $task.Principal.UserId
                RunLevel        = $task.Principal.RunLevel
                LogonType       = $task.Principal.LogonType
                Actions         = $actions
                Triggers        = $triggers
                LastRunTime     = $info.LastRunTime
                NextRunTime     = $info.NextRunTime
                LastResultCode  = $resultCode
                LastResultText  = $resultText
                Succeeded       = $succeeded
                MissedRuns      = $info.NumberOfMissedRuns
                Hidden          = $task.Settings.Hidden
                Suspicious      = [bool]$suspicious
                Description     = $task.Description
            }
        }

        if ($cimSession) { Remove-CimSession -CimSession $cimSession -ErrorAction SilentlyContinue }
    }
}
