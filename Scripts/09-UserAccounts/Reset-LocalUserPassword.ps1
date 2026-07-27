<#
.SYNOPSIS
    Resets a local account password and can unlock or enable the account.

.DESCRIPTION
    The local-account equivalent of a helpdesk password reset. Generates a strong password
    if you do not supply one, optionally forces a change at next sign-in, and reports the
    account state before and after so you can see what actually changed.

.PARAMETER Name
    Account names to reset.

.PARAMETER ComputerName
    Computers to act on. Defaults to the local machine.

.PARAMETER NewPassword
    Password to set. If omitted, a strong one is generated and returned.

.PARAMETER ForceChangeAtLogon
    Require a password change at next sign-in. Default on.

.PARAMETER EnableAccount
    Enable the account if it is disabled.

.PARAMETER PasswordLength
    Length of the generated password. Default 20.

.EXAMPLE
    .\Reset-LocalUserPassword.ps1 -Name jdoe

.EXAMPLE
    .\Reset-LocalUserPassword.ps1 -Name svc_app -ComputerName APP01 -ForceChangeAtLogon:$false

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. The generated password is returned
    in the output; deliver it out of band and clear your console history afterwards.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory, ValueFromPipeline, Position = 0)][string[]]$Name,
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [securestring]$NewPassword,
    [bool]$ForceChangeAtLogon = $true,
    [switch]$EnableAccount,
    [ValidateRange(12, 128)][int]$PasswordLength = 20
)

begin {
    function New-StrongPassword {
        param([int]$Length)
        $upper   = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
        $lower   = 'abcdefghijkmnopqrstuvwxyz'
        $digits  = '23456789'
        $symbols = '!@#$%^&*-_=+'
        $all     = $upper + $lower + $digits + $symbols

        $chars = @(
            $upper[(Get-Random -Maximum $upper.Length)]
            $lower[(Get-Random -Maximum $lower.Length)]
            $digits[(Get-Random -Maximum $digits.Length)]
            $symbols[(Get-Random -Maximum $symbols.Length)]
        )
        $chars += 1..($Length - 4) | ForEach-Object { $all[(Get-Random -Maximum $all.Length)] }
        -join ($chars | Sort-Object { Get-Random })
    }
}

process {
    foreach ($computer in $ComputerName) {
        $isLocal = ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost')

        foreach ($accountName in $Name) {

            # --- State before ---
            $before = try {
                if ($isLocal) {
                    Get-LocalUser -Name $accountName -ErrorAction Stop |
                        Select-Object Name, Enabled, PasswordLastSet, LastLogon, PasswordExpires
                }
                else {
                    Invoke-Command -ComputerName $computer -ScriptBlock {
                        Get-LocalUser -Name $using:accountName -ErrorAction Stop |
                            Select-Object Name, Enabled, PasswordLastSet, LastLogon, PasswordExpires
                    } -ErrorAction Stop
                }
            }
            catch {
                Write-Warning "[$computer] Account '$accountName' not found: $($_.Exception.Message)"
                continue
            }

            $plainPassword  = $null
            $securePassword = $NewPassword
            if (-not $securePassword) {
                $plainPassword  = New-StrongPassword -Length $PasswordLength
                $securePassword = ConvertTo-SecureString -String $plainPassword -AsPlainText -Force
            }

            if (-not $PSCmdlet.ShouldProcess("$computer\$accountName", 'Reset password')) { continue }

            $apply = {
                param($Account, $SecurePwd, $ForceChange, $Enable)

                $actions = [System.Collections.Generic.List[string]]::new()

                Set-LocalUser -Name $Account -Password $SecurePwd -ErrorAction Stop
                $actions.Add('Password reset')

                if ($Enable) {
                    $user = Get-LocalUser -Name $Account
                    if (-not $user.Enabled) {
                        Enable-LocalUser -Name $Account -ErrorAction Stop
                        $actions.Add('Account enabled')
                    }
                }

                if ($ForceChange) {
                    try {
                        $adsiUser = [ADSI]"WinNT://$env:COMPUTERNAME/$Account,user"
                        $adsiUser.PasswordExpired = 1
                        $adsiUser.SetInfo()
                        $actions.Add('Must change at next logon')
                    }
                    catch { $actions.Add("Could not flag for change at logon: $($_.Exception.Message)") }
                }

                $after = Get-LocalUser -Name $Account | Select-Object Enabled, PasswordLastSet
                [pscustomobject]@{
                    Actions        = ($actions -join '; ')
                    NowEnabled     = $after.Enabled
                    PasswordLastSet= $after.PasswordLastSet
                }
            }

            try {
                $result = if ($isLocal) {
                    & $apply $accountName $securePassword $ForceChangeAtLogon $EnableAccount.IsPresent
                }
                else {
                    Invoke-Command -ComputerName $computer -ScriptBlock $apply `
                        -ArgumentList $accountName, $securePassword, $ForceChangeAtLogon, $EnableAccount.IsPresent -ErrorAction Stop
                }

                Write-Host "[$computer] Reset password for '$accountName'." -ForegroundColor Green

                [pscustomobject]@{
                    ComputerName       = $computer
                    Name               = $accountName
                    Success            = $true
                    NewPassword        = $plainPassword
                    WasEnabled         = $before.Enabled
                    NowEnabled         = $result.NowEnabled
                    PasswordLastSetBefore = $before.PasswordLastSet
                    PasswordLastSetAfter  = $result.PasswordLastSet
                    LastLogon          = $before.LastLogon
                    Actions            = $result.Actions
                    ResetOn            = Get-Date
                }
            }
            catch {
                Write-Warning "[$computer] Reset failed for '$accountName': $($_.Exception.Message)"
                [pscustomobject]@{
                    ComputerName = $computer; Name = $accountName; Success = $false
                    NewPassword = $null; Actions = "Failed: $($_.Exception.Message)"; ResetOn = Get-Date
                }
            }
        }
    }
}

end {
    Write-Warning 'Any generated passwords appear in the output above. Deliver them securely and clear your console history.'
}
