<#
.SYNOPSIS
    Monitors a folder for file changes in real time.
.DESCRIPTION
    Uses FileSystemWatcher to detect and log file creation, modification, deletion, and renames.
.PARAMETER Path
    Directory to watch.
.PARAMETER Filter
    File filter pattern. Default "*.*".
.EXAMPLE
    .\20-Watch-FolderChanges.ps1 -Path "C:\DropFolder"
#>

param(
    [Parameter(Mandatory)]
    [string]$Path,

    [string]$Filter = "*.*"
)

if (-not (Test-Path $Path)) {
    Write-Error "Path not found: $Path"
    return
}

Write-Host "Watching $Path for changes (Ctrl+C to stop)..." -ForegroundColor Cyan

$watcher = New-Object System.IO.FileSystemWatcher
$watcher.Path = $Path
$watcher.Filter = $Filter
$watcher.IncludeSubdirectories = $true
$watcher.EnableRaisingEvents = $true

$action = {
    $details = $Event.SourceEventArgs
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] $($details.ChangeType): $($details.FullPath)" -ForegroundColor Yellow
}

Register-ObjectEvent $watcher "Created" -Action $action | Out-Null
Register-ObjectEvent $watcher "Changed" -Action $action | Out-Null
Register-ObjectEvent $watcher "Deleted" -Action $action | Out-Null
Register-ObjectEvent $watcher "Renamed" -Action $action | Out-Null

try {
    while ($true) { Start-Sleep -Seconds 1 }
}
finally {
    $watcher.EnableRaisingEvents = $false
    Get-EventSubscriber | Unregister-Event
    $watcher.Dispose()
    Write-Host "Stopped watching." -ForegroundColor Cyan
}
