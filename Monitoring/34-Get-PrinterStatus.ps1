<#
.SYNOPSIS
    Lists all printers and their current status.
.DESCRIPTION
    Reports on installed printers, including queue status, port, and driver information.
.EXAMPLE
    .\34-Get-PrinterStatus.ps1
#>

$printers = Get-Printer -ErrorAction SilentlyContinue

if (-not $printers) {
    Write-Host "No printers found." -ForegroundColor Yellow
    return
}

foreach ($printer in $printers) {
    $jobs = Get-PrintJob -PrinterName $printer.Name -ErrorAction SilentlyContinue

    [PSCustomObject]@{
        Name       = $printer.Name
        Status     = $printer.PrinterStatus
        Type       = $printer.Type
        Port       = $printer.PortName
        Driver     = $printer.DriverName
        Shared     = $printer.Shared
        QueuedJobs = ($jobs | Measure-Object).Count
    }
}
