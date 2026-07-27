<#
.SYNOPSIS
    Reports BitLocker encryption status for every volume, with recovery key escrow state.

.DESCRIPTION
    Shows which volumes are encrypted, the protection status, encryption method and how far
    along an in-progress encryption is. Also reports whether a recovery password protector
    exists and, where AD is available, whether that key has actually been backed up to the
    directory. An encrypted disk with no escrowed key is a data-loss incident waiting to
    happen.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER UnprotectedOnly
    Return only volumes that are not fully protected.

.PARAMETER CheckAdEscrow
    Check whether recovery keys are present in Active Directory. Requires RSAT.

.EXAMPLE
    .\Get-BitLockerStatus.ps1

.EXAMPLE
    .\Get-BitLockerStatus.ps1 -ComputerName (Get-Content .\laptops.txt) -UnprotectedOnly

.NOTES
    Part of the PowerShell Tool Box. Requires elevation and the BitLocker module.
    Recovery key IDs are reported; the keys themselves are not.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$UnprotectedOnly,
    [switch]$CheckAdEscrow
)

begin {
    $adAvailable = $false
    if ($CheckAdEscrow) {
        if (Get-Module -ListAvailable -Name ActiveDirectory) {
            Import-Module ActiveDirectory -ErrorAction SilentlyContinue
            $adAvailable = $true
        }
        else {
            Write-Warning 'ActiveDirectory module not available; AD escrow will not be checked.'
        }
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $volumes = if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
                Get-BitLockerVolume -ErrorAction Stop
            }
            else {
                Invoke-Command -ComputerName $computer -ScriptBlock { Get-BitLockerVolume } -ErrorAction Stop
            }
        }
        catch {
            Write-Warning "[$computer] BitLocker query failed: $($_.Exception.Message)"
            continue
        }

        # Check AD once per computer, not per volume.
        $adKeyCount = $null
        if ($adAvailable) {
            try {
                $computerObject = Get-ADComputer -Filter "Name -eq '$(($computer -split '\.')[0])'" -ErrorAction Stop
                $adKeyCount = @(Get-ADObject -Filter { objectClass -eq 'msFVE-RecoveryInformation' } `
                    -SearchBase $computerObject.DistinguishedName -ErrorAction Stop).Count
            }
            catch {
                Write-Verbose "[$computer] AD escrow lookup failed: $($_.Exception.Message)"
            }
        }

        foreach ($volume in $volumes) {
            $recoveryProtectors = @($volume.KeyProtector | Where-Object KeyProtectorType -eq 'RecoveryPassword')
            $protectorTypes     = ($volume.KeyProtector.KeyProtectorType | Sort-Object -Unique) -join ', '

            $fullyProtected = ($volume.ProtectionStatus -eq 'On' -and $volume.VolumeStatus -eq 'FullyEncrypted')

            if ($UnprotectedOnly -and $fullyProtected) { continue }

            [pscustomobject]@{
                ComputerName        = $computer
                MountPoint          = $volume.MountPoint
                VolumeType          = $volume.VolumeType
                ProtectionStatus    = $volume.ProtectionStatus
                VolumeStatus        = $volume.VolumeStatus
                EncryptionPercent   = $volume.EncryptionPercentage
                EncryptionMethod    = $volume.EncryptionMethod
                AutoUnlockEnabled   = $volume.AutoUnlockEnabled
                KeyProtectors       = $protectorTypes
                RecoveryKeyCount    = $recoveryProtectors.Count
                RecoveryKeyIds      = (($recoveryProtectors.KeyProtectorId) -join ', ')
                AdEscrowedKeys      = $adKeyCount
                CapacityGB          = [math]::Round($volume.CapacityGB, 2)
                FullyProtected      = $fullyProtected
                Risk                = if (-not $fullyProtected -and $volume.VolumeType -eq 'OperatingSystem') {
                                          'OS volume is not fully protected'
                                      }
                                      elseif ($recoveryProtectors.Count -eq 0 -and $volume.ProtectionStatus -eq 'On') {
                                          'Encrypted with NO recovery password protector'
                                      }
                                      elseif ($adAvailable -and $adKeyCount -eq 0 -and $volume.ProtectionStatus -eq 'On') {
                                          'Recovery key is not escrowed to Active Directory'
                                      }
                                      else { 'OK' }
                CheckedOn           = Get-Date
            }
        }
    }
}
