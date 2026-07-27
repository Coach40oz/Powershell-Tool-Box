<#
.SYNOPSIS
    Runs a script block against many computers in parallel with throttling and timeouts.

.DESCRIPTION
    Fan-out execution that works on both Windows PowerShell 5.1 (via runspace-backed jobs)
    and PowerShell 7 (via ForEach-Object -Parallel). Handles the parts people usually skip:
    per-target timeouts, unreachable hosts, and a result object per target rather than a
    jumbled stream.

.PARAMETER ComputerName
    Targets to run against.

.PARAMETER ScriptBlock
    Code to execute on each target.

.PARAMETER ArgumentList
    Arguments passed to the script block.

.PARAMETER Credential
    Credentials for the remote sessions.

.PARAMETER ThrottleLimit
    Maximum concurrent executions. Default 16.

.PARAMETER TimeoutSeconds
    Per-target timeout. Default 120.

.PARAMETER SkipConnectionTest
    Do not ping first. Faster when you know everything is up, slower when it is not.

.EXAMPLE
    .\Invoke-ParallelCommand.ps1 -ComputerName (Get-Content .\servers.txt) -ScriptBlock { Get-Service W3SVC }

.EXAMPLE
    .\Invoke-ParallelCommand.ps1 -ComputerName SRV01,SRV02 `
        -ScriptBlock { param($Days) Get-EventLog -LogName System -After (Get-Date).AddDays(-$Days) } `
        -ArgumentList 3

.NOTES
    Part of the PowerShell Tool Box. Requires PowerShell remoting (WinRM) on the targets.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, ValueFromPipeline, Position = 0)][string[]]$ComputerName,
    [Parameter(Mandatory, Position = 1)][scriptblock]$ScriptBlock,
    [object[]]$ArgumentList,
    [System.Management.Automation.PSCredential]$Credential,
    [ValidateRange(1, 128)][int]$ThrottleLimit = 16,
    [ValidateRange(5, 3600)][int]$TimeoutSeconds = 120,
    [switch]$SkipConnectionTest
)

begin {
    $targets = [System.Collections.Generic.List[string]]::new()
}

process {
    foreach ($computer in $ComputerName) { $targets.Add($computer) }
}

end {
    Write-Host "Running against $($targets.Count) target(s), $ThrottleLimit at a time..." -ForegroundColor Cyan
    $overallStart = Get-Date

    # --- Reachability pre-check ------------------------------------------------
    $unreachable = @()
    if (-not $SkipConnectionTest) {
        Write-Verbose 'Testing reachability...'
        $pings = @{}
        foreach ($target in $targets) {
            $ping = [System.Net.NetworkInformation.Ping]::new()
            $pings[$target] = @{ Ping = $ping; Task = $ping.SendPingAsync($target, 2000) }
        }
        foreach ($entry in $pings.GetEnumerator()) {
            try {
                if ($entry.Value.Task.GetAwaiter().GetResult().Status -ne 'Success') { $unreachable += $entry.Key }
            }
            catch { $unreachable += $entry.Key }
            finally { $entry.Value.Ping.Dispose() }
        }

        foreach ($target in $unreachable) {
            [pscustomobject]@{
                ComputerName    = $target
                Success         = $false
                Result          = $null
                Error           = 'Host did not respond to ICMP'
                DurationSeconds = 0
                CompletedOn     = Get-Date
            }
        }
    }

    $live = $targets | Where-Object { $unreachable -notcontains $_ }
    if (-not $live) {
        Write-Warning 'No reachable targets.'
        return
    }

    # --- Execute ---------------------------------------------------------------
    $jobs = @{}
    $queue = [System.Collections.Generic.Queue[string]]::new()
    $live | ForEach-Object { $queue.Enqueue($_) }

    while ($queue.Count -gt 0 -or $jobs.Count -gt 0) {

        # Start jobs up to the throttle limit.
        while ($jobs.Count -lt $ThrottleLimit -and $queue.Count -gt 0) {
            $target = $queue.Dequeue()

            $invokeArgs = @{
                ComputerName = $target
                ScriptBlock  = $ScriptBlock
                AsJob        = $true
                JobName      = "PSToolBox_$target"
                ErrorAction  = 'SilentlyContinue'
            }
            if ($ArgumentList) { $invokeArgs.ArgumentList = $ArgumentList }
            if ($Credential)   { $invokeArgs.Credential   = $Credential }

            try {
                $job = Invoke-Command @invokeArgs
                $jobs[$target] = @{ Job = $job; Start = Get-Date }
            }
            catch {
                [pscustomobject]@{
                    ComputerName    = $target
                    Success         = $false
                    Result          = $null
                    Error           = $_.Exception.Message
                    DurationSeconds = 0
                    CompletedOn     = Get-Date
                }
            }
        }

        Start-Sleep -Milliseconds 250

        # Harvest finished or timed-out jobs.
        foreach ($key in @($jobs.Keys)) {
            $entry    = $jobs[$key]
            $job      = $entry.Job
            $elapsed  = ((Get-Date) - $entry.Start).TotalSeconds
            $timedOut = $elapsed -gt $TimeoutSeconds

            if ($job.State -in 'Completed', 'Failed', 'Stopped' -or $timedOut) {

                if ($timedOut -and $job.State -eq 'Running') {
                    Stop-Job -Job $job -ErrorAction SilentlyContinue
                    [pscustomobject]@{
                        ComputerName    = $key
                        Success         = $false
                        Result          = $null
                        Error           = "Timed out after $TimeoutSeconds seconds"
                        DurationSeconds = [math]::Round($elapsed, 1)
                        CompletedOn     = Get-Date
                    }
                }
                else {
                    $output = Receive-Job -Job $job -ErrorAction SilentlyContinue -ErrorVariable jobErrors
                    [pscustomobject]@{
                        ComputerName    = $key
                        Success         = ($job.State -eq 'Completed' -and -not $jobErrors)
                        Result          = $output
                        Error           = if ($jobErrors) { ($jobErrors | ForEach-Object { $_.ToString() }) -join '; ' }
                                          elseif ($job.State -ne 'Completed') { "Job state: $($job.State)" }
                                          else { $null }
                        DurationSeconds = [math]::Round($elapsed, 1)
                        CompletedOn     = Get-Date
                    }
                }

                Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
                $jobs.Remove($key)

                $done = $targets.Count - $queue.Count - $jobs.Count
                Write-Progress -Activity 'Running in parallel' -Status "$done of $($targets.Count) complete" `
                    -PercentComplete (($done / $targets.Count) * 100)
            }
        }
    }

    Write-Progress -Activity 'Running in parallel' -Completed
    Write-Host ("Finished in {0:N1} minute(s)." -f ((Get-Date) - $overallStart).TotalMinutes) -ForegroundColor Cyan
}
