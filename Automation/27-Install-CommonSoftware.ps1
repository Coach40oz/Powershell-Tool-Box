<#
.SYNOPSIS
    Installs a standard set of software using winget.
.DESCRIPTION
    Automates new workstation setup by installing common tools via Windows Package Manager.
.PARAMETER Packages
    Array of winget package IDs to install. A default set is provided.
.EXAMPLE
    .\27-Install-CommonSoftware.ps1
    .\27-Install-CommonSoftware.ps1 -Packages "Google.Chrome","Mozilla.Firefox"
#>

param(
    [string[]]$Packages = @(
        "Google.Chrome",
        "Mozilla.Firefox",
        "Microsoft.VisualStudioCode",
        "Notepad++.Notepad++",
        "7zip.7zip",
        "VideoLAN.VLC",
        "PuTTY.PuTTY",
        "WinSCP.WinSCP",
        "Microsoft.PowerShell",
        "Git.Git"
    )
)

$winget = Get-Command winget -ErrorAction SilentlyContinue
if (-not $winget) {
    Write-Error "winget is not installed. Please install App Installer from the Microsoft Store."
    return
}

foreach ($package in $Packages) {
    Write-Host "Installing $package..." -ForegroundColor Cyan
    winget install --id $package --accept-source-agreements --accept-package-agreements --silent

    if ($LASTEXITCODE -eq 0) {
        Write-Host "  Installed $package successfully." -ForegroundColor Green
    }
    else {
        Write-Warning "  Failed or already installed: $package"
    }
}
