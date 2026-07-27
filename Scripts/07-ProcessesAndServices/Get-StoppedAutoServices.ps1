<#
.SYNOPSIS
    Finds services set to start automatically that are not running, and can restart them.

.DESCRIPTION
    A service configured for automatic start but sitting stopped is usually either a crash or
    a misconfiguration. This script finds them, filters out the ones Windows legitimately
    leaves stopped, and can attempt a restart with a report of what recovered.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER Restart
    Attempt to start each stopped service found.

.PARAMETER ExcludeService
    Service names to ignore, in addition to the built-in exclusion list.

.PARAMETER IncludeDelayedStart
    Include delayed-start services, which are often simply not up yet on a fresh boot.

.EXAMPLE
    .\Get-StoppedAutoServices.ps1

.EXAMPLE
    .\Get-StoppedAutoServices.ps1 -ComputerName (Get-Content .\servers.txt) -Restart -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Requires administrative rights to restart services.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$Restart,
    [string[]]$ExcludeService,
    [switch]$IncludeDelayedStart
)

begin {
    # Services Windows sets to Automatic but routinely leaves stopped.
    $knownIdle = @(
        'gupdate', 'gupdatem', 'RemoteRegistry', 'sppsvc', 'MapsBroker'
        'dbupdate', 'dbupdatem', 'edgeupdate', 'edgeupdatem'
        'CDPUserSvc', 'OneSyncSvc', 'WbioSrvc', 'ShellHWDetection'
    )
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{
                ClassName   = 'Win32_Service'
                Filter      = "StartMode='Auto' AND State!='Running'"
                ErrorAction = 'Stop'
            }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            $services = Get-CimInstance @cimArgs
        }
        catch {
            Write-Warning "[$computer] Service query failed: $($_.Exception.Message)"
            continue
        }

        foreach ($service in $services) {
            if ($knownIdle -contains $service.Name)    { continue }
            if ($ExcludeService -contains $service.Name) { continue }

            # Delayed-start services report DelayedAutoStart on modern Windows.
            $isDelayed = $service.DelayedAutoStart
            if ($isDelayed -and -not $IncludeDelayedStart) {
                Write-Verbose "Skipping delayed-start service '$($service.Name)'."
                continue
            }

            $action = 'Reported only'

            if ($Restart) {
                if ($PSCmdlet.ShouldProcess("$computer\$($service.Name)", 'Start service')) {
                    try {
                        $startArgs = @{ Name = $service.Name; ErrorAction = 'Stop' }
                        if ($cimArgs.ComputerName) {
                            # A $using: expression must be a plain variable, so capture the name first.
                            $targetService = $service.Name
                            Invoke-Command -ComputerName $computer -ScriptBlock {
                                Start-Service -Name $using:targetService -ErrorAction Stop
                            } -ErrorAction Stop
                        }
                        else {
                            Start-Service @startArgs
                        }

                        Start-Sleep -Seconds 2

                        $recheckArgs = @{
                            ClassName   = 'Win32_Service'
                            Filter      = "Name='$($service.Name)'"
                            ErrorAction = 'SilentlyContinue'
                        }
                        if ($cimArgs.ContainsKey('ComputerName')) { $recheckArgs.ComputerName = $computer }

                        $recheck = Get-CimInstance @recheckArgs
                        $action = if ($recheck -and $recheck.State -eq 'Running') { 'Started successfully' }
                                  elseif (-not $recheck) { 'Start issued; state could not be confirmed' }
                                  else { "Start command issued but state is $($recheck.State)" }
                    }
                    catch {
                        $action = "Start failed: $($_.Exception.Message)"
                    }
                }
                else { $action = 'WhatIf' }
            }

            [pscustomobject]@{
                ComputerName  = $computer
                Name          = $service.Name
                DisplayName   = $service.DisplayName
                State         = $service.State
                StartMode     = $service.StartMode
                DelayedStart  = $isDelayed
                StartName     = $service.StartName
                PathName      = $service.PathName
                ExitCode      = $service.ExitCode
                Description   = $service.Description
                Action        = $action
                CheckedOn     = Get-Date
            }
        }
    }
}
