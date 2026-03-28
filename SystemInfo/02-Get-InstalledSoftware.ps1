<#
.SYNOPSIS
    Lists all installed software from the registry.
.DESCRIPTION
    Queries both 32-bit and 64-bit registry uninstall keys to produce a complete software list.
.EXAMPLE
    .\02-Get-InstalledSoftware.ps1
    .\02-Get-InstalledSoftware.ps1 | Export-Csv -Path software.csv -NoTypeInformation
#>

$registryPaths = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
)

$software = foreach ($path in $registryPaths) {
    Get-ItemProperty -Path $path -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName } |
        Select-Object DisplayName, DisplayVersion, Publisher, InstallDate
}

$software | Sort-Object DisplayName -Unique | Format-Table -AutoSize
