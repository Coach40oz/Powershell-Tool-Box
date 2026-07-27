<#
.SYNOPSIS
    Shows the processes consuming the most CPU or memory, with owner and path.

.DESCRIPTION
    Task Manager's top-of-list, but scriptable and remotable. CPU percentage is calculated
    from two samples rather than the cumulative total the Process object exposes, so the
    number reflects what the process is doing now.

.PARAMETER ComputerName
    Computer to query. Defaults to the local machine.

.PARAMETER SortBy
    CPU, Memory or Handles. Default CPU.

.PARAMETER Top
    Number of processes to return. Default 15.

.PARAMETER SampleSeconds
    Interval between the two CPU samples. Default 2.

.PARAMETER IncludeOwner
    Resolve the owning user for each process. Slower but often the point of the exercise.

.EXAMPLE
    .\Get-TopProcesses.ps1 -SortBy Memory -Top 10

.EXAMPLE
    .\Get-TopProcesses.ps1 -IncludeOwner | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [ValidateSet('CPU', 'Memory', 'Handles')][string]$SortBy = 'CPU',
    [ValidateRange(1, 200)][int]$Top = 15,
    [ValidateRange(1, 60)][int]$SampleSeconds = 2,
    [switch]$IncludeOwner
)

$isLocal = ($ComputerName -eq $env:COMPUTERNAME -or $ComputerName -eq 'localhost')

$sample = {
    param($Interval, $WithOwner)

    $cpuCount = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors

    # Two samples of cumulative CPU time give us a usable percentage.
    $first = @{}
    Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        $first[$_.Id] = @{ Cpu = $_.CPU; Time = Get-Date }
    }

    Start-Sleep -Seconds $Interval

    $owners = @{}
    if ($WithOwner) {
        Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | ForEach-Object {
            $proc = $_
            $owner = try {
                $info = Invoke-CimMethod -InputObject $proc -MethodName GetOwner -ErrorAction Stop
                if ($info.User) { "$($info.Domain)\$($info.User)" } else { $null }
            } catch { $null }
            $owners[[int]$proc.ProcessId] = $owner
        }
    }

    Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        $proc = $_
        $prior = $first[$proc.Id]

        $cpuPercent = if ($prior -and $null -ne $proc.CPU -and $null -ne $prior.Cpu) {
            $elapsed = ((Get-Date) - $prior.Time).TotalSeconds
            if ($elapsed -gt 0) {
                [math]::Round(((($proc.CPU - $prior.Cpu) / $elapsed) / $cpuCount) * 100, 2)
            } else { 0 }
        } else { $null }

        # StartTime and Path throw for protected processes; resolve them first.
        $startTime = try { $proc.StartTime } catch { $null }
        $procPath  = try { $proc.Path } catch { $null }

        [pscustomobject]@{
            ComputerName   = $env:COMPUTERNAME
            ProcessName    = $proc.ProcessName
            Id             = $proc.Id
            CpuPercent     = $cpuPercent
            TotalCpuSeconds= if ($proc.CPU) { [math]::Round($proc.CPU, 1) } else { $null }
            WorkingSetMB   = [math]::Round($proc.WorkingSet64 / 1MB, 2)
            PrivateMemoryMB= [math]::Round($proc.PrivateMemorySize64 / 1MB, 2)
            Handles        = $proc.HandleCount
            Threads        = $proc.Threads.Count
            StartTime      = $startTime
            Owner          = $owners[[int]$proc.Id]
            Path           = $procPath
            Responding     = $proc.Responding
        }
    }
}

try {
    $processes = if ($isLocal) {
        & $sample $SampleSeconds $IncludeOwner.IsPresent
    }
    else {
        Invoke-Command -ComputerName $ComputerName -ScriptBlock $sample `
            -ArgumentList $SampleSeconds, $IncludeOwner.IsPresent -ErrorAction Stop
    }
}
catch {
    throw "[$ComputerName] Could not sample processes: $($_.Exception.Message)"
}

$sortProperty = switch ($SortBy) {
    'CPU'     { 'CpuPercent' }
    'Memory'  { 'WorkingSetMB' }
    'Handles' { 'Handles' }
}

$processes | Sort-Object -Property $sortProperty -Descending | Select-Object -First $Top
