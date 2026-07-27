<#
.SYNOPSIS
    Lists installed software by reading the uninstall registry keys.

.DESCRIPTION
    Reads both the 64-bit and 32-bit uninstall hives plus per-user installs. This is far
    faster and safer than Win32_Product, which triggers an MSI reconfiguration on every row.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER Name
    Optional wildcard filter applied to the display name.

.PARAMETER IncludeUpdates
    Include entries that look like hotfixes or security updates (excluded by default).

.EXAMPLE
    .\Get-InstalledSoftware.ps1 -Name '*Adobe*'

.EXAMPLE
    .\Get-InstalledSoftware.ps1 -ComputerName SRV01 | Sort-Object DisplayName | Format-Table

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [string]$Name = '*',
    [switch]$IncludeUpdates
)

$scriptBlock = {
    param($NameFilter, $WithUpdates)

    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -and $_.DisplayName -like $NameFilter } |
        Where-Object { $WithUpdates -or $_.DisplayName -notmatch '^(Security Update|Update for|Hotfix)' } |
        ForEach-Object {
            $installDate = $null
            if ($_.InstallDate -match '^\d{8}$') {
                $installDate = [datetime]::ParseExact($_.InstallDate, 'yyyyMMdd', $null)
            }
            [pscustomobject]@{
                ComputerName    = $env:COMPUTERNAME
                DisplayName     = $_.DisplayName
                DisplayVersion  = $_.DisplayVersion
                Publisher       = $_.Publisher
                InstallDate     = $installDate
                EstimatedSizeMB = if ($_.EstimatedSize) { [math]::Round($_.EstimatedSize / 1KB, 2) } else { $null }
                InstallLocation = $_.InstallLocation
                UninstallString = $_.UninstallString
                Architecture    = if ($_.PSPath -match 'WOW6432Node') { 'x86' } else { 'x64' }
            }
        } |
        Sort-Object DisplayName -Unique
}

foreach ($computer in $ComputerName) {
    try {
        if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
            & $scriptBlock $Name $IncludeUpdates.IsPresent
        }
        else {
            Invoke-Command -ComputerName $computer -ScriptBlock $scriptBlock `
                -ArgumentList $Name, $IncludeUpdates.IsPresent -ErrorAction Stop
        }
    }
    catch {
        Write-Warning "[$computer] Software query failed: $($_.Exception.Message)"
    }
}
