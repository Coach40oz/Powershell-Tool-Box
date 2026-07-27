<#
.SYNOPSIS
    Continuously monitors free disk space and raises an alert when a drive drops too low.

.DESCRIPTION
    Polls the specified computers on an interval, writes each reading to a CSV log and
    triggers an alert action the first time a drive crosses the threshold. Alerts are
    de-duplicated so you get one notification per drive per incident, not one per poll.

.PARAMETER ComputerName
    Computers to monitor. Defaults to the local machine.

.PARAMETER ThresholdPercent
    Percent free at or below which an alert fires. Default 10.

.PARAMETER IntervalSeconds
    Seconds between polls. Default 300.

.PARAMETER LogPath
    CSV file that every reading is appended to.

.PARAMETER AlertAction
    Script block invoked on alert. Receives the drive object as $args[0]. Defaults to a
    console warning and an event log entry.

.PARAMETER MaxChecks
    Stop after this many polling cycles. Default 0 (run until stopped with Ctrl+C).

.EXAMPLE
    .\Watch-DiskSpace.ps1 -ThresholdPercent 15 -IntervalSeconds 60

.EXAMPLE
    .\Watch-DiskSpace.ps1 -ComputerName SRV01 -AlertAction { param($d) Send-MailMessage -To ops@corp.com -Subject "Low disk on $($d.ComputerName)" }

.NOTES
    Part of the PowerShell Tool Box. Intended to run as a scheduled task or in a console window.
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [ValidateRange(1, 99)][int]$ThresholdPercent = 10,
    [ValidateRange(5, 86400)][int]$IntervalSeconds = 300,
    [string]$LogPath = (Join-Path $env:TEMP 'DiskSpaceMonitor.csv'),
    [scriptblock]$AlertAction,
    [int]$MaxChecks = 0
)

if (-not $AlertAction) {
    $AlertAction = {
        param($Drive)
        Write-Warning ("ALERT: {0} {1} is at {2}% free ({3} GB remaining)." -f `
            $Drive.ComputerName, $Drive.Drive, $Drive.PercentFree, $Drive.FreeGB)
        try {
            $source = 'PSToolBoxDiskMonitor'
            if (-not [System.Diagnostics.EventLog]::SourceExists($source)) {
                New-EventLog -LogName Application -Source $source -ErrorAction Stop
            }
            Write-EventLog -LogName Application -Source $source -EventId 9001 -EntryType Warning `
                -Message ("Low disk space on {0} {1}: {2}% free." -f $Drive.ComputerName, $Drive.Drive, $Drive.PercentFree)
        }
        catch { Write-Verbose "Event log write skipped: $($_.Exception.Message)" }
    }
}

$alerted = @{}
$check   = 0

Write-Host "Monitoring $($ComputerName -join ', ') every $IntervalSeconds second(s). Ctrl+C to stop." -ForegroundColor Cyan
Write-Host "Log: $LogPath" -ForegroundColor DarkGray

while ($true) {
    $check++

    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{ ClassName = 'Win32_LogicalDisk'; Filter = 'DriveType=3'; ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            foreach ($disk in Get-CimInstance @cimArgs) {
                if (-not $disk.Size) { continue }

                $percentFree = [math]::Round(($disk.FreeSpace / $disk.Size) * 100, 2)
                $reading = [pscustomobject]@{
                    Timestamp    = Get-Date
                    ComputerName = $computer
                    Drive        = $disk.DeviceID
                    TotalGB      = [math]::Round($disk.Size / 1GB, 2)
                    FreeGB       = [math]::Round($disk.FreeSpace / 1GB, 2)
                    PercentFree  = $percentFree
                    BelowThreshold = ($percentFree -le $ThresholdPercent)
                }

                $reading | Export-Csv -Path $LogPath -NoTypeInformation -Append
                $reading

                $key = "$computer|$($disk.DeviceID)"
                if ($reading.BelowThreshold) {
                    if (-not $alerted.ContainsKey($key)) {
                        $alerted[$key] = $true
                        & $AlertAction $reading
                    }
                }
                elseif ($alerted.ContainsKey($key)) {
                    $alerted.Remove($key)
                    Write-Host "RECOVERED: $key is back above $ThresholdPercent% free." -ForegroundColor Green
                }
            }
        }
        catch {
            Write-Warning "[$computer] Poll failed: $($_.Exception.Message)"
        }
    }

    if ($MaxChecks -gt 0 -and $check -ge $MaxChecks) {
        Write-Host "Completed $MaxChecks check(s)." -ForegroundColor Cyan
        break
    }

    Start-Sleep -Seconds $IntervalSeconds
}
