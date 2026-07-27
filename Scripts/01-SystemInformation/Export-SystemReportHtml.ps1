<#
.SYNOPSIS
    Builds a single self-contained HTML health report for a computer.

.DESCRIPTION
    Gathers OS, hardware, disk, network, service and update information and renders it as a
    styled HTML page you can email or attach to a ticket. No external CSS or scripts.

.PARAMETER ComputerName
    Computer to report on. Defaults to the local machine.

.PARAMETER Path
    Output HTML file. Defaults to .\SystemReport-<computer>-<date>.html in the current folder.

.PARAMETER Show
    Open the report in the default browser when finished.

.EXAMPLE
    .\Export-SystemReportHtml.ps1 -Show

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [string]$Path,
    [switch]$Show
)

if (-not $Path) {
    $Path = Join-Path (Get-Location) ("SystemReport-{0}-{1}.html" -f $ComputerName, (Get-Date -Format 'yyyyMMdd-HHmm'))
}

$cimArgs = @{ ErrorAction = 'SilentlyContinue' }
if ($ComputerName -ne $env:COMPUTERNAME -and $ComputerName -ne 'localhost') {
    $cimArgs.ComputerName = $ComputerName
}

Write-Verbose 'Collecting data...'

$os   = Get-CimInstance Win32_OperatingSystem @cimArgs
$cs   = Get-CimInstance Win32_ComputerSystem @cimArgs
$bios = Get-CimInstance Win32_BIOS @cimArgs

$summary = [pscustomobject]@{
    'Computer'      = $ComputerName
    'Operating System' = $os.Caption
    'Version'       = "$($os.Version) (Build $($os.BuildNumber))"
    'Manufacturer'  = $cs.Manufacturer
    'Model'         = $cs.Model
    'Serial Number' = $bios.SerialNumber
    'Memory (GB)'   = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
    'Last Boot'     = $os.LastBootUpTime
    'Uptime (days)' = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1)
}

$disks = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' @cimArgs | ForEach-Object {
    [pscustomobject]@{
        Drive       = $_.DeviceID
        Label       = $_.VolumeName
        'Size (GB)' = [math]::Round($_.Size / 1GB, 2)
        'Free (GB)' = [math]::Round($_.FreeSpace / 1GB, 2)
        'Free %'    = if ($_.Size) { [math]::Round(($_.FreeSpace / $_.Size) * 100, 1) } else { 0 }
    }
}

$network = Get-CimInstance Win32_NetworkAdapterConfiguration -Filter 'IPEnabled=True' @cimArgs | ForEach-Object {
    [pscustomobject]@{
        Adapter     = $_.Description
        'IP Address'= ($_.IPAddress -join ', ')
        Gateway     = ($_.DefaultIPGateway -join ', ')
        DNS         = ($_.DNSServerSearchOrder -join ', ')
        MAC         = $_.MACAddress
    }
}

$services = Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State='Stopped'" @cimArgs |
    Select-Object @{n='Service';e={$_.DisplayName}}, @{n='Name';e={$_.Name}}, @{n='Start Mode';e={$_.StartMode}}

$errors = Get-WinEvent -FilterHashtable @{ LogName='System'; Level=1,2; StartTime=(Get-Date).AddDays(-7) } `
    -MaxEvents 15 -ErrorAction SilentlyContinue |
    Select-Object @{n='Time';e={$_.TimeCreated}}, @{n='Source';e={$_.ProviderName}}, Id,
                  @{n='Message';e={ ($_.Message -split "`n")[0] }}

$style = @'
<style>
 body { font-family: Segoe UI, Arial, sans-serif; margin: 24px; color: #222; background: #fafafa; }
 h1 { color: #0b5394; border-bottom: 3px solid #0b5394; padding-bottom: 8px; }
 h2 { color: #0b5394; margin-top: 32px; }
 table { border-collapse: collapse; width: 100%; background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,.1); }
 th { background: #0b5394; color: #fff; text-align: left; padding: 8px 10px; font-weight: 600; }
 td { border-bottom: 1px solid #e4e4e4; padding: 7px 10px; vertical-align: top; }
 tr:nth-child(even) td { background: #f6f8fa; }
 .footer { margin-top: 32px; font-size: 12px; color: #777; }
</style>
'@

$fragments = @(
    "<h1>System Report &ndash; $ComputerName</h1>"
    "<p>Generated $(Get-Date -Format 'dddd, dd MMMM yyyy HH:mm') by $env:USERNAME</p>"
    '<h2>Summary</h2>'
    ($summary | ConvertTo-Html -As List -Fragment)
    '<h2>Disks</h2>'
    ($disks | ConvertTo-Html -Fragment)
    '<h2>Network Adapters</h2>'
    ($network | ConvertTo-Html -Fragment)
    '<h2>Automatic Services Not Running</h2>'
    $(if ($services) { $services | ConvertTo-Html -Fragment } else { '<p>None &mdash; all automatic services are running.</p>' })
    '<h2>Recent System Errors (7 days)</h2>'
    $(if ($errors) { $errors | ConvertTo-Html -Fragment } else { '<p>No errors or critical events logged.</p>' })
    '<p class="footer">PowerShell Tool Box &mdash; Export-SystemReportHtml.ps1</p>'
)

ConvertTo-Html -Head $style -Title "System Report - $ComputerName" -Body ($fragments -join "`n") |
    Out-File -FilePath $Path -Encoding utf8

Write-Host "Report saved to: $Path" -ForegroundColor Green
if ($Show) { Invoke-Item -Path $Path }

Get-Item -Path $Path
