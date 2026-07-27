<#
.SYNOPSIS
    Restarts a service and its dependents in the correct order, verifying the result.

.DESCRIPTION
    Restart-Service will happily leave dependent services stopped. This script maps the
    dependency tree, stops dependents first, restarts the target, brings dependents back up,
    and waits for each to actually reach Running rather than assuming it did.

.PARAMETER Name
    Service names to restart.

.PARAMETER ComputerName
    Computers to act on. Defaults to the local machine.

.PARAMETER TimeoutSeconds
    How long to wait for each service to reach its target state. Default 60.

.PARAMETER Force
    Kill the service process if it will not stop cleanly within the timeout.

.EXAMPLE
    .\Restart-ServiceSafely.ps1 -Name Spooler

.EXAMPLE
    .\Restart-ServiceSafely.ps1 -Name W3SVC -ComputerName WEB01,WEB02 -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Requires administrative rights on the target.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory, ValueFromPipeline, Position = 0)][string[]]$Name,
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [ValidateRange(5, 900)][int]$TimeoutSeconds = 60,
    [switch]$Force
)

begin {
    function Wait-ServiceState {
        param($Service, [string]$State, [int]$Timeout)
        $deadline = (Get-Date).AddSeconds($Timeout)
        while ((Get-Date) -lt $deadline) {
            $Service.Refresh()
            if ($Service.Status -eq $State) { return $true }
            Start-Sleep -Milliseconds 500
        }
        return $false
    }
}

process {
    foreach ($computer in $ComputerName) {
        foreach ($serviceName in $Name) {

            $getArgs = @{ Name = $serviceName; ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $getArgs.ComputerName = $computer
            }

            try {
                $service = Get-Service @getArgs
            }
            catch {
                Write-Warning "[$computer] Service '$serviceName' not found: $($_.Exception.Message)"
                continue
            }

            $dependents = @($service.DependentServices | Where-Object Status -eq 'Running')
            $startTime  = Get-Date
            $steps      = [System.Collections.Generic.List[string]]::new()

            if ($dependents) {
                Write-Verbose "'$serviceName' has $($dependents.Count) running dependent(s): $($dependents.Name -join ', ')"
            }

            if (-not $PSCmdlet.ShouldProcess("$computer\$serviceName", "Restart (with $($dependents.Count) dependent(s))")) {
                continue
            }

            $success = $true

            # --- Stop dependents, deepest first ---
            foreach ($dependent in $dependents) {
                try {
                    Stop-Service -InputObject $dependent -Force -ErrorAction Stop
                    if (Wait-ServiceState -Service $dependent -State 'Stopped' -Timeout $TimeoutSeconds) {
                        $steps.Add("Stopped dependent '$($dependent.Name)'")
                    }
                    else {
                        $steps.Add("Dependent '$($dependent.Name)' did not stop in time")
                        $success = $false
                    }
                }
                catch {
                    $steps.Add("Failed to stop dependent '$($dependent.Name)': $($_.Exception.Message)")
                    $success = $false
                }
            }

            # --- Stop the target ---
            try {
                Stop-Service -InputObject $service -Force -ErrorAction Stop
                if (-not (Wait-ServiceState -Service $service -State 'Stopped' -Timeout $TimeoutSeconds)) {
                    if ($Force) {
                        Write-Warning "'$serviceName' did not stop; terminating its process."
                        $cimArgs = @{ ClassName = 'Win32_Service'; Filter = "Name='$serviceName'"; ErrorAction = 'SilentlyContinue' }
                        if ($getArgs.ComputerName) { $cimArgs.ComputerName = $computer }
                        $pid_ = (Get-CimInstance @cimArgs).ProcessId
                        if ($pid_ -and $pid_ -gt 0) {
                            Stop-Process -Id $pid_ -Force -ErrorAction SilentlyContinue
                            $steps.Add("Force-killed process $pid_")
                        }
                    }
                    else {
                        $steps.Add("Service did not stop within $TimeoutSeconds seconds")
                        $success = $false
                    }
                }
                else { $steps.Add('Stopped target service') }
            }
            catch {
                $steps.Add("Stop failed: $($_.Exception.Message)")
                $success = $false
            }

            # --- Start the target ---
            try {
                Start-Service -InputObject $service -ErrorAction Stop
                if (Wait-ServiceState -Service $service -State 'Running' -Timeout $TimeoutSeconds) {
                    $steps.Add('Started target service')
                }
                else {
                    $steps.Add("Service did not reach Running within $TimeoutSeconds seconds")
                    $success = $false
                }
            }
            catch {
                $steps.Add("Start failed: $($_.Exception.Message)")
                $success = $false
            }

            # --- Restart dependents ---
            foreach ($dependent in $dependents) {
                try {
                    Start-Service -InputObject $dependent -ErrorAction Stop
                    if (Wait-ServiceState -Service $dependent -State 'Running' -Timeout $TimeoutSeconds) {
                        $steps.Add("Restarted dependent '$($dependent.Name)'")
                    }
                    else {
                        $steps.Add("Dependent '$($dependent.Name)' did not restart")
                        $success = $false
                    }
                }
                catch {
                    $steps.Add("Failed to restart dependent '$($dependent.Name)': $($_.Exception.Message)")
                    $success = $false
                }
            }

            $service.Refresh()

            [pscustomobject]@{
                ComputerName   = $computer
                ServiceName    = $serviceName
                DisplayName    = $service.DisplayName
                FinalStatus    = $service.Status
                Success        = $success
                DependentCount = $dependents.Count
                Dependents     = ($dependents.Name -join ', ')
                DurationSeconds= [math]::Round(((Get-Date) - $startTime).TotalSeconds, 1)
                Steps          = ($steps -join ' | ')
            }
        }
    }
}
