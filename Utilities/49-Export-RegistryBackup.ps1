<#
.SYNOPSIS
    Exports a registry key and its subkeys for backup.
.DESCRIPTION
    Creates a .reg backup file of a specified registry path that can be re-imported if needed.
.PARAMETER RegistryPath
    Registry path to export (e.g., "HKLM:\SOFTWARE\MyApp").
.PARAMETER OutputPath
    Directory to save the backup file. Default is current directory.
.EXAMPLE
    .\49-Export-RegistryBackup.ps1 -RegistryPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run"
#>

param(
    [Parameter(Mandatory)]
    [string]$RegistryPath,

    [string]$OutputPath = "."
)

if (-not (Test-Path $RegistryPath)) {
    Write-Error "Registry path not found: $RegistryPath"
    return
}

$safeName = ($RegistryPath -replace '[:\\]', '_' -replace '/', '_').TrimStart('_')
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$fileName = "${safeName}_backup_${timestamp}.reg"
$fullPath = Join-Path $OutputPath $fileName

# Convert PowerShell registry path to reg.exe format
$regPath = $RegistryPath -replace '^HKLM:', 'HKEY_LOCAL_MACHINE' `
                          -replace '^HKCU:', 'HKEY_CURRENT_USER' `
                          -replace '^HKCR:', 'HKEY_CLASSES_ROOT'

reg export $regPath $fullPath /y 2>&1 | Out-Null

if ($LASTEXITCODE -eq 0) {
    Write-Host "Registry backup saved: $fullPath" -ForegroundColor Green
}
else {
    Write-Error "Failed to export registry key."
}
