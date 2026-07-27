<#
.SYNOPSIS
    Runs the standard Windows repair and maintenance sequence with results.

.DESCRIPTION
    Runs system file and component store repairs in the order that actually works: DISM
    restores the component store first, then SFC uses it to repair system files. Also
    optionally checks disks, clears caches and rebuilds the search index. Each step reports
    what it found rather than dumping raw console output.

.PARAMETER Task
    Which tasks to run. Default DISM, SFC and DiskCheck.

.PARAMETER Drive
    Drive letters for the disk check. Defaults to the system drive.

.PARAMETER SkipReboot
    Do not offer a reboot even if a repair requires one.

.EXAMPLE
    .\Invoke-SystemMaintenance.ps1

.EXAMPLE
    .\Invoke-SystemMaintenance.ps1 -Task DISM,SFC,ClearCaches,RebuildSearchIndex

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. DISM and SFC each take 10-30
    minutes on a slow disk, so do not run this against a machine someone is mid-meeting on.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('DISM', 'SFC', 'DiskCheck', 'ClearCaches', 'RebuildSearchIndex', 'FlushDns', 'ResetWinsock')]
    [string[]]$Task = @('DISM', 'SFC', 'DiskCheck'),

    [string[]]$Drive = @($env:SystemDrive),
    [switch]$SkipReboot
)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'This script must be run from an elevated PowerShell session.'
}

$results = [System.Collections.Generic.List[object]]::new()
$rebootRequired = $false

function Invoke-MaintenanceStep {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$Name, [scriptblock]$Action)

    if (-not $PSCmdlet.ShouldProcess($env:COMPUTERNAME, $Name)) {
        return [pscustomobject]@{ Task = $Name; Success = $null; Duration = $null; Finding = 'Skipped (WhatIf)'; Detail = $null }
    }

    Write-Host "`n=== $Name ===" -ForegroundColor Cyan
    $start = Get-Date
    try {
        $outcome = & $Action
        [pscustomobject]@{
            Task     = $Name
            Success  = $outcome.Success
            Duration = [math]::Round(((Get-Date) - $start).TotalMinutes, 1)
            Finding  = $outcome.Finding
            Detail   = $outcome.Detail
        }
    }
    catch {
        [pscustomobject]@{
            Task     = $Name
            Success  = $false
            Duration = [math]::Round(((Get-Date) - $start).TotalMinutes, 1)
            Finding  = 'Step threw an error'
            Detail   = $_.Exception.Message
        }
    }
}

# --- DISM: repair the component store ------------------------------------------
if ($Task -contains 'DISM') {
    $results.Add((Invoke-MaintenanceStep -Name 'DISM /RestoreHealth' -Action {
        Write-Host 'Repairing the component store. This can take 15-30 minutes...' -ForegroundColor Yellow
        $output = & dism.exe /Online /Cleanup-Image /RestoreHealth 2>&1 | Out-String
        $exitCode = $LASTEXITCODE

        @{
            Success = ($exitCode -eq 0)
            Finding = if ($output -match 'The restore operation completed successfully') {
                          'Component store repaired successfully'
                      } elseif ($output -match 'no component store corruption') {
                          'No corruption detected'
                      } elseif ($exitCode -eq 0) { 'Completed' }
                      else { "DISM returned exit code $exitCode" }
            Detail  = ($output -split "`r?`n" | Where-Object { $_ -match 'Error|corrupt|success' } | Select-Object -First 3) -join ' | '
        }
    }))
}

# --- SFC: repair system files --------------------------------------------------
if ($Task -contains 'SFC') {
    $results.Add((Invoke-MaintenanceStep -Name 'SFC /scannow' -Action {
        Write-Host 'Scanning system files. This can take 10-20 minutes...' -ForegroundColor Yellow
        $output = & sfc.exe /scannow 2>&1 | Out-String
        # sfc writes UTF-16 to the console, which can leave null bytes in the captured text.
        $clean = $output -replace "`0", ''

        $findingText = if ($clean -match 'did not find any integrity violations') {
                           'No integrity violations found'
                       } elseif ($clean -match 'successfully repaired them') {
                           'Corrupt files found and repaired'
                       } elseif ($clean -match 'unable to fix some of them') {
                           'Corrupt files found that could NOT be repaired - see CBS.log'
                       } else { 'Completed; review CBS.log for details' }

        @{
            Success = ($clean -notmatch 'unable to fix')
            Finding = $findingText
            Detail  = 'Log: %SystemRoot%\Logs\CBS\CBS.log'
        }
    }))

    if (($results | Where-Object Task -eq 'SFC /scannow').Finding -match 'repaired') {
        $rebootRequired = $true
    }
}

# --- Disk check ----------------------------------------------------------------
if ($Task -contains 'DiskCheck') {
    foreach ($driveLetter in $Drive) {
        $letter = $driveLetter.TrimEnd(':', '\')
        $results.Add((Invoke-MaintenanceStep -Name "Disk check ${letter}:" -Action {
            $scan = Repair-Volume -DriveLetter $letter -Scan -ErrorAction Stop
            @{
                Success = ($scan -eq 'NoErrorsFound')
                Finding = switch ($scan) {
                    'NoErrorsFound'  { 'No file system errors' }
                    'ErrorsFound'    { 'Errors found - run Repair-Volume -SpotFix or schedule a full chkdsk' }
                    default          { "Scan result: $scan" }
                }
                Detail = "Volume ${letter}:"
            }
        }))
    }
}

# --- Cache cleanup -------------------------------------------------------------
if ($Task -contains 'ClearCaches') {
    $results.Add((Invoke-MaintenanceStep -Name 'Clear caches' -Action {
        $freed = 0L
        $targets = @(
            "$env:SystemRoot\Temp"
            $env:TEMP
            "$env:SystemRoot\SoftwareDistribution\Download"
            "$env:SystemRoot\Prefetch"
        )
        foreach ($target in $targets) {
            if (-not (Test-Path -LiteralPath $target)) { continue }
            $before = (Get-ChildItem -LiteralPath $target -Recurse -Force -File -ErrorAction SilentlyContinue |
                Measure-Object -Property Length -Sum).Sum
            Get-ChildItem -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            $after = (Get-ChildItem -LiteralPath $target -Recurse -Force -File -ErrorAction SilentlyContinue |
                Measure-Object -Property Length -Sum).Sum
            $freed += ([long]$before - [long]$after)
        }
        @{
            Success = $true
            Finding = "Reclaimed $([math]::Round($freed / 1MB, 2)) MB"
            Detail  = ($targets -join '; ')
        }
    }))
}

# --- Search index --------------------------------------------------------------
if ($Task -contains 'RebuildSearchIndex') {
    $results.Add((Invoke-MaintenanceStep -Name 'Rebuild search index' -Action {
        Stop-Service -Name WSearch -Force -ErrorAction Stop
        $dataPath = "$env:ProgramData\Microsoft\Search\Data\Applications\Windows"
        Get-ChildItem -LiteralPath $dataPath -Filter 'Windows.edb' -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Start-Service -Name WSearch -ErrorAction Stop
        @{
            Success = $true
            Finding = 'Index database removed; Windows will rebuild it in the background'
            Detail  = 'Search results will be incomplete until the rebuild finishes'
        }
    }))
}

# --- Network cache -------------------------------------------------------------
if ($Task -contains 'FlushDns') {
    $results.Add((Invoke-MaintenanceStep -Name 'Flush DNS cache' -Action {
        $output = & ipconfig /flushdns 2>&1 | Out-String
        @{ Success = ($LASTEXITCODE -eq 0); Finding = 'DNS resolver cache flushed'; Detail = $output.Trim() }
    }))
}

if ($Task -contains 'ResetWinsock') {
    $results.Add((Invoke-MaintenanceStep -Name 'Reset Winsock' -Action {
        $output = & netsh winsock reset 2>&1 | Out-String
        @{ Success = ($LASTEXITCODE -eq 0); Finding = 'Winsock catalog reset - reboot required'; Detail = $output.Trim() }
    }))
    $rebootRequired = $true
}

# --- Summary -------------------------------------------------------------------
Write-Host "`n=== Summary ===" -ForegroundColor Cyan
$results

if ($rebootRequired -and -not $SkipReboot) {
    Write-Warning 'One or more repairs require a reboot to take effect.'
}

$failed = @($results | Where-Object { $_.Success -eq $false }).Count
if ($failed) { Write-Warning "$failed task(s) reported a problem." }
else { Write-Host 'All maintenance tasks completed.' -ForegroundColor Green }
