<#
.SYNOPSIS
    Uninstalls software by name, using the registry uninstall string.

.DESCRIPTION
    Finds matching installations across the 64-bit, 32-bit and per-user uninstall hives and
    runs their uninstaller, converting MSI uninstall strings to a silent form. Always shows
    what it matched before acting, because a loose wildcard can match more than you meant.

.PARAMETER Name
    Display name to match. Wildcards supported.

.PARAMETER ComputerName
    Computers to act on. Defaults to the local machine.

.PARAMETER Silent
    Add silent switches to the uninstall command. On by default for MSI packages.

.PARAMETER ListOnly
    Show matches without uninstalling anything.

.EXAMPLE
    .\Uninstall-Software.ps1 -Name '*Java*' -ListOnly

.EXAMPLE
    .\Uninstall-Software.ps1 -Name 'Adobe Acrobat Reader*' -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Requires elevation for machine-wide installs.
    Non-MSI uninstallers vary wildly in their silent switches; some will still prompt.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory, Position = 0)][string]$Name,
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [bool]$Silent = $true,
    [switch]$ListOnly
)

$find = {
    param($NamePattern)

    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -and $_.DisplayName -like $NamePattern -and $_.UninstallString } |
        ForEach-Object {
            [pscustomobject]@{
                ComputerName    = $env:COMPUTERNAME
                DisplayName     = $_.DisplayName
                DisplayVersion  = $_.DisplayVersion
                Publisher       = $_.Publisher
                UninstallString = $_.UninstallString
                QuietUninstall  = $_.QuietUninstallString
                ProductCode     = if ($_.PSChildName -match '^\{[0-9A-Fa-f-]{36}\}$') { $_.PSChildName } else { $null }
                InstallLocation = $_.InstallLocation
                RegistryKey     = $_.PSPath
            }
        }
}

foreach ($computer in $ComputerName) {
    try {
        $found = if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
            & $find $Name
        }
        else {
            Invoke-Command -ComputerName $computer -ScriptBlock $find -ArgumentList $Name -ErrorAction Stop
        }
    }
    catch {
        Write-Warning "[$computer] Software search failed: $($_.Exception.Message)"
        continue
    }

    if (-not $found) {
        Write-Warning "[$computer] No installed software matched '$Name'."
        continue
    }

    Write-Host "[$computer] $(@($found).Count) match(es) for '$Name':" -ForegroundColor Cyan
    $found | ForEach-Object { Write-Host "  - $($_.DisplayName) $($_.DisplayVersion)" }

    if ($ListOnly) {
        $found | ForEach-Object { $_ | Add-Member -NotePropertyName Result -NotePropertyValue 'Listed only' -PassThru }
        continue
    }

    foreach ($app in $found) {
        if (-not $PSCmdlet.ShouldProcess("$computer\$($app.DisplayName)", 'Uninstall')) {
            $app | Add-Member -NotePropertyName Result -NotePropertyValue 'WhatIf' -PassThru
            continue
        }

        # Build a command line that will run without user interaction where possible.
        $command = $null
        $arguments = $null

        if ($app.ProductCode) {
            $command   = 'msiexec.exe'
            $arguments = "/x $($app.ProductCode) /qn /norestart"
        }
        elseif ($app.QuietUninstall) {
            if ($app.QuietUninstall -match '^"([^"]+)"\s*(.*)$') {
                $command   = $Matches[1]
                $arguments = $Matches[2]
            }
            else {
                $parts = $app.QuietUninstall -split ' ', 2
                $command   = $parts[0]
                $arguments = if ($parts.Count -gt 1) { $parts[1] } else { '' }
            }
        }
        else {
            $uninstallString = $app.UninstallString
            if ($uninstallString -match '^"([^"]+)"\s*(.*)$') {
                $command   = $Matches[1]
                $arguments = $Matches[2]
            }
            else {
                $parts = $uninstallString -split ' ', 2
                $command   = $parts[0]
                $arguments = if ($parts.Count -gt 1) { $parts[1] } else { '' }
            }

            if ($Silent -and $arguments -notmatch '/S|/quiet|/qn|--silent') {
                # Best-effort silent switch; installers differ.
                $arguments = "$arguments /S".Trim()
            }
        }

        Write-Host "  Running: $command $arguments" -ForegroundColor DarkGray

        $result = try {
            if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
                $process = Start-Process -FilePath $command -ArgumentList $arguments -Wait -PassThru -NoNewWindow -ErrorAction Stop
                $exitCode = $process.ExitCode
            }
            else {
                $exitCode = Invoke-Command -ComputerName $computer -ScriptBlock {
                    param($Cmd, $Arg)
                    (Start-Process -FilePath $Cmd -ArgumentList $Arg -Wait -PassThru -NoNewWindow).ExitCode
                } -ArgumentList $command, $arguments -ErrorAction Stop
            }

            switch ($exitCode) {
                0    { 'Uninstalled successfully' }
                1605 { 'Not installed (already removed)' }
                1641 { 'Uninstalled; reboot initiated' }
                3010 { 'Uninstalled; reboot required' }
                default { "Exit code $exitCode" }
            }
        }
        catch {
            "Failed: $($_.Exception.Message)"
        }

        Write-Host "  Result: $result" -ForegroundColor $(if ($result -like '*success*' -or $result -like '*reboot*') { 'Green' } else { 'Yellow' })

        $app | Add-Member -NotePropertyName Result -NotePropertyValue $result -PassThru
    }
}
