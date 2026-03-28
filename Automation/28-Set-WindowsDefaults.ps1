<#
.SYNOPSIS
    Applies common Windows configuration defaults for new workstations.
.DESCRIPTION
    Sets useful registry and system settings such as showing file extensions,
    disabling hibernation, and setting power plan to high performance.
.EXAMPLE
    .\28-Set-WindowsDefaults.ps1
#>

#Requires -RunAsAdministrator

Write-Host "Applying Windows defaults..." -ForegroundColor Cyan

# Show file extensions
Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" `
    -Name "HideFileExt" -Value 0
Write-Host "  File extensions: visible" -ForegroundColor Green

# Show hidden files
Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" `
    -Name "Hidden" -Value 1
Write-Host "  Hidden files: visible" -ForegroundColor Green

# Disable hibernation
powercfg /hibernate off
Write-Host "  Hibernation: disabled" -ForegroundColor Green

# Set power plan to High Performance
$highPerf = powercfg -list | Select-String "High performance"
if ($highPerf) {
    $guid = ($highPerf -split '\s+')[3]
    powercfg /setactive $guid
    Write-Host "  Power plan: High Performance" -ForegroundColor Green
}

# Enable Remote Desktop
Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server" `
    -Name "fDenyTSConnections" -Value 0
Enable-NetFirewallRule -DisplayGroup "Remote Desktop" -ErrorAction SilentlyContinue
Write-Host "  Remote Desktop: enabled" -ForegroundColor Green

# Set timezone (adjust as needed)
# Set-TimeZone -Id "Eastern Standard Time"

Write-Host "`nDone. A restart may be needed for some changes." -ForegroundColor Yellow
