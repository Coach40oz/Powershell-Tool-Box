<#
.SYNOPSIS
    Lists the saved Wi-Fi profiles on the local machine.

.DESCRIPTION
    Parses netsh wlan output into objects: profile name, authentication, encryption and
    connection mode. Useful for auditing which networks a laptop will auto-join, and for
    removing stale or insecure (open / WEP) profiles before handing a device out.

.PARAMETER Name
    Filter to profiles matching this name. Wildcards supported.

.PARAMETER IncludeKey
    Also retrieve the stored network key for each profile. Requires an elevated session.
    Only use this to recover credentials for networks you administer, and be aware the
    keys will appear in the output and in any transcript or file you export to.

.PARAMETER InsecureOnly
    Return only profiles using open or WEP security.

.EXAMPLE
    .\Get-WifiProfileReport.ps1

.EXAMPLE
    .\Get-WifiProfileReport.ps1 -InsecureOnly

.NOTES
    Part of the PowerShell Tool Box. Windows only; requires a WLAN adapter.
#>
[CmdletBinding()]
param(
    [string]$Name = '*',
    [switch]$IncludeKey,
    [switch]$InsecureOnly
)

if ($IncludeKey) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        Write-Warning '-IncludeKey requires an elevated session. Keys will be reported as "Access denied".'
    }
}

$profileOutput = netsh wlan show profiles 2>&1
if ($LASTEXITCODE -ne 0 -or $profileOutput -match 'not running|no wireless') {
    throw 'Could not read WLAN profiles. Is the WLAN AutoConfig service running and a Wi-Fi adapter present?'
}

$profileNames = $profileOutput |
    Select-String -Pattern '^\s*All User Profile\s*:\s*(.+)$' |
    ForEach-Object { $_.Matches[0].Groups[1].Value.Trim() } |
    Where-Object { $_ -like $Name }

if (-not $profileNames) {
    Write-Warning "No saved Wi-Fi profiles matched '$Name'."
    return
}

foreach ($profileName in $profileNames) {
    $detailArgs = @('wlan', 'show', 'profile', "name=$profileName")
    if ($IncludeKey) { $detailArgs += 'key=clear' }

    $detail = & netsh @detailArgs 2>&1

    function Get-Field {
        param([string]$Pattern)
        $line = $detail | Select-String -Pattern $Pattern | Select-Object -First 1
        if ($line) { $line.Matches[0].Groups[1].Value.Trim() } else { $null }
    }

    $auth       = Get-Field '^\s*Authentication\s*:\s*(.+)$'
    $encryption = Get-Field '^\s*Cipher\s*:\s*(.+)$'
    $mode       = Get-Field '^\s*Connection mode\s*:\s*(.+)$'
    $autoSwitch = Get-Field '^\s*AutoSwitch\s*:\s*(.+)$'
    $key        = if ($IncludeKey) { Get-Field '^\s*Key Content\s*:\s*(.+)$' } else { $null }

    $isInsecure = $auth -match 'Open|WEP|Shared'

    if ($InsecureOnly -and -not $isInsecure) { continue }

    $result = [pscustomobject]@{
        ProfileName    = $profileName
        Authentication = $auth
        Encryption     = $encryption
        ConnectionMode = $mode
        AutoSwitch     = $autoSwitch
        Insecure       = [bool]$isInsecure
        Recommendation = if ($isInsecure) { 'Open or legacy security - consider removing this profile' } else { 'OK' }
    }

    if ($IncludeKey) {
        $result | Add-Member -NotePropertyName NetworkKey `
            -NotePropertyValue $(if ($key) { $key } else { 'Not stored or access denied' })
    }

    $result
}
