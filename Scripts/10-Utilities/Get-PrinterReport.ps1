<#
.SYNOPSIS
    Reports installed printers, their ports, drivers and queue state.

.DESCRIPTION
    Printing problems are usually one of three things: a stuck queue, an offline port, or a
    driver mismatch. This script reports all three in one view, and can clear stuck jobs.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER IncludeJobs
    Also list current print jobs.

.PARAMETER ClearStuckJobs
    Delete jobs that have been in the queue longer than -StuckAfterMinutes.

.PARAMETER StuckAfterMinutes
    Age at which a job counts as stuck. Default 30.

.PARAMETER ProblemsOnly
    Only report printers in an error or offline state.

.EXAMPLE
    .\Get-PrinterReport.ps1 -IncludeJobs

.EXAMPLE
    .\Get-PrinterReport.ps1 -ComputerName PRINTSRV01 -ClearStuckJobs -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Requires administrative access to clear jobs.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$IncludeJobs,
    [switch]$ClearStuckJobs,
    [int]$StuckAfterMinutes = 30,
    [switch]$ProblemsOnly
)

begin {
    $statusMap = @{
        1 = 'Other'; 2 = 'Unknown'; 3 = 'Idle'; 4 = 'Printing'; 5 = 'Warming up'
        6 = 'Stopped printing'; 7 = 'Offline'
    }
}

process {
    foreach ($computer in $ComputerName) {
        $cimArgs = @{ ErrorAction = 'Stop' }
        if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
            $cimArgs.ComputerName = $computer
        }

        try {
            $printers = Get-CimInstance -ClassName Win32_Printer @cimArgs
        }
        catch {
            Write-Warning "[$computer] Printer query failed: $($_.Exception.Message)"
            continue
        }

        # Port and driver detail, fetched once.
        $ports   = @{}
        $drivers = @{}
        try {
            Get-CimInstance -ClassName Win32_TCPIPPrinterPort @cimArgs | ForEach-Object { $ports[$_.Name] = $_ }
            Get-CimInstance -ClassName Win32_PrinterDriver @cimArgs | ForEach-Object { $drivers[$_.Name -replace ',.*$', ''] = $_ }
        }
        catch { Write-Verbose "[$computer] Port/driver detail unavailable: $($_.Exception.Message)" }

        foreach ($printer in $printers) {
            $jobs = @()
            if ($IncludeJobs -or $ClearStuckJobs) {
                try {
                    $escapedName = $printer.Name -replace '\\', '\\\\'
                    $jobs = @(Get-CimInstance -ClassName Win32_PrintJob -Filter "Name LIKE '$escapedName%'" @cimArgs)
                }
                catch { Write-Verbose "[$computer] Could not read jobs for '$($printer.Name)': $($_.Exception.Message)" }
            }

            $stuckJobs = @($jobs | Where-Object {
                $_.TimeSubmitted -and ((Get-Date) - $_.TimeSubmitted).TotalMinutes -gt $StuckAfterMinutes
            })

            $port = $ports[$printer.PortName]

            $issues = [System.Collections.Generic.List[string]]::new()
            if ($printer.WorkOffline)      { $issues.Add('Marked offline') }
            if ($printer.PrinterStatus -eq 7) { $issues.Add('Printer reports offline') }
            if ($printer.DetectedErrorState -gt 2) { $issues.Add("Error state $($printer.DetectedErrorState)") }
            if ($stuckJobs.Count)          { $issues.Add("$($stuckJobs.Count) job(s) stuck over $StuckAfterMinutes min") }
            if ($printer.ExtendedPrinterStatus -eq 7) { $issues.Add('Paper jam or offline') }

            if ($ProblemsOnly -and $issues.Count -eq 0) { continue }

            # --- Clear stuck jobs ---
            $cleared = 0
            if ($ClearStuckJobs -and $stuckJobs.Count) {
                foreach ($job in $stuckJobs) {
                    if ($PSCmdlet.ShouldProcess("$computer\$($printer.Name) job $($job.JobId)", 'Delete stuck print job')) {
                        try {
                            Remove-CimInstance -InputObject $job -ErrorAction Stop
                            $cleared++
                        }
                        catch { Write-Warning "Could not delete job $($job.JobId): $($_.Exception.Message)" }
                    }
                }
                if ($cleared) {
                    Write-Host "[$computer] Cleared $cleared stuck job(s) from '$($printer.Name)'." -ForegroundColor Green
                }
            }

            [pscustomobject]@{
                ComputerName     = $computer
                RecordType       = 'Printer'
                Name             = $printer.Name
                ShareName        = $printer.ShareName
                Shared           = $printer.Shared
                Default          = $printer.Default
                PortName         = $printer.PortName
                PortAddress      = $port.HostAddress
                DriverName       = $printer.DriverName
                DriverVersion    = $drivers[$printer.DriverName].Version
                Location         = $printer.Location
                Status           = if ($statusMap.ContainsKey([int]$printer.PrinterStatus)) { $statusMap[[int]$printer.PrinterStatus] } else { 'Unknown' }
                WorkOffline      = $printer.WorkOffline
                Network          = $printer.Network
                QueuedJobs       = @($jobs).Count
                StuckJobs        = $stuckJobs.Count
                JobsCleared      = $cleared
                Issues           = ($issues -join '; ')
                Healthy          = ($issues.Count -eq 0)
            }

            # --- Individual jobs ---
            if ($IncludeJobs) {
                foreach ($job in $jobs) {
                    $ageMinutes = if ($job.TimeSubmitted) {
                        [math]::Round(((Get-Date) - $job.TimeSubmitted).TotalMinutes, 1)
                    } else { $null }

                    [pscustomobject]@{
                        ComputerName  = $computer
                        RecordType    = 'PrintJob'
                        Name          = $printer.Name
                        JobId         = $job.JobId
                        Document      = $job.Document
                        Owner         = $job.Owner
                        Status        = $job.JobStatus
                        PagesPrinted  = $job.PagesPrinted
                        TotalPages    = $job.TotalPages
                        SizeKB        = if ($job.Size) { [math]::Round($job.Size / 1KB, 1) } else { $null }
                        Submitted     = $job.TimeSubmitted
                        AgeMinutes    = $ageMinutes
                        Issues        = if ($ageMinutes -gt $StuckAfterMinutes) { 'Stuck in the queue' } else { $null }
                        Healthy       = ($ageMinutes -le $StuckAfterMinutes)
                    }
                }
            }
        }
    }
}
