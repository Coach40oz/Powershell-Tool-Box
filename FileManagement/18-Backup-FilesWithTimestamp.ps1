<#
.SYNOPSIS
    Creates a timestamped backup copy of files or folders.
.DESCRIPTION
    Copies the source to a destination with an appended timestamp, useful for quick local backups.
.PARAMETER Source
    File or folder path to back up.
.PARAMETER Destination
    Directory where the backup will be stored.
.EXAMPLE
    .\18-Backup-FilesWithTimestamp.ps1 -Source "C:\Config" -Destination "D:\Backups"
#>

param(
    [Parameter(Mandatory)]
    [string]$Source,

    [Parameter(Mandatory)]
    [string]$Destination
)

if (-not (Test-Path $Source)) {
    Write-Error "Source path not found: $Source"
    return
}

$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$itemName = (Get-Item $Source).Name
$backupName = "${itemName}_backup_${timestamp}"
$backupPath = Join-Path $Destination $backupName

if (-not (Test-Path $Destination)) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
}

if ((Get-Item $Source).PSIsContainer) {
    Copy-Item -Path $Source -Destination $backupPath -Recurse -Force
}
else {
    $extension = [System.IO.Path]::GetExtension($Source)
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($Source)
    $backupPath = Join-Path $Destination "${baseName}_backup_${timestamp}${extension}"
    Copy-Item -Path $Source -Destination $backupPath -Force
}

Write-Host "Backup created: $backupPath" -ForegroundColor Green
