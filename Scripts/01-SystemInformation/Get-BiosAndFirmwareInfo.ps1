<#
.SYNOPSIS
    Reports BIOS/UEFI firmware details, boot mode and Secure Boot state.

.DESCRIPTION
    Collects firmware vendor, version and release date, then determines whether the machine
    booted in UEFI or Legacy mode and whether Secure Boot is enabled. Useful when planning
    Windows 11 upgrades or chasing firmware-level bugs.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.EXAMPLE
    .\Get-BiosAndFirmwareInfo.ps1 -ComputerName PC01,PC02 | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Secure Boot state requires an elevated session.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{ ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }

            $bios = Get-CimInstance -ClassName Win32_BIOS @cimArgs
            $cs   = Get-CimInstance -ClassName Win32_ComputerSystem @cimArgs
            $tpm  = Get-CimInstance -Namespace root\cimv2\security\microsofttpm -ClassName Win32_Tpm @cimArgs -ErrorAction SilentlyContinue

            $bootMode = try {
                if ((Get-CimInstance -ClassName Win32_DiskPartition @cimArgs |
                        Where-Object { $_.Type -match 'GPT' })) { 'UEFI' } else { 'Legacy/BIOS' }
            } catch { 'Unknown' }

            $secureBoot = try {
                if ($cimArgs.ContainsKey('ComputerName')) {
                    Invoke-Command -ComputerName $computer -ScriptBlock { Confirm-SecureBootUEFI } -ErrorAction Stop
                } else {
                    Confirm-SecureBootUEFI -ErrorAction Stop
                }
            } catch { 'Unavailable' }

            [pscustomobject]@{
                ComputerName    = $computer
                Manufacturer    = $bios.Manufacturer
                BiosVersion     = $bios.SMBIOSBIOSVersion
                BiosReleaseDate = $bios.ReleaseDate
                SerialNumber    = $bios.SerialNumber
                SystemModel     = $cs.Model
                BootMode        = $bootMode
                SecureBoot      = $secureBoot
                TpmPresent      = [bool]$tpm
                TpmVersion      = if ($tpm) { $tpm.SpecVersion } else { $null }
                TpmEnabled      = if ($tpm) { $tpm.IsEnabled_InitialValue } else { $null }
            }
        }
        catch {
            Write-Warning "[$computer] Firmware query failed: $($_.Exception.Message)"
        }
    }
}
