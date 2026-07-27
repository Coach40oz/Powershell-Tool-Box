<#
.SYNOPSIS
    Unlocks Active Directory accounts and optionally resets their password.

.DESCRIPTION
    The everyday helpdesk task, with the safety rails: it reports the account's state before
    and after, can reset the password to a generated value, and can re-enable a disabled
    account. Password input is handled as a SecureString.

.PARAMETER Identity
    One or more SamAccountNames to unlock.

.PARAMETER ResetPassword
    Also reset the password.

.PARAMETER NewPassword
    Password to set. If omitted with -ResetPassword, a strong one is generated and returned.

.PARAMETER ChangeAtNextLogon
    Require a password change at next sign-in. Default on when resetting.

.PARAMETER EnableAccount
    Re-enable the account if it is disabled.

.EXAMPLE
    .\Unlock-ADUserAccount.ps1 -Identity jdoe

.EXAMPLE
    .\Unlock-ADUserAccount.ps1 -Identity jdoe,asmith -ResetPassword

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT) and account
    operator rights. Generated passwords appear in the output; deliver them out of band and
    do not leave them in a transcript.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory, ValueFromPipeline, Position = 0)][string[]]$Identity,
    [switch]$ResetPassword,
    [securestring]$NewPassword,
    [bool]$ChangeAtNextLogon = $true,
    [switch]$EnableAccount
)

begin {
    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw 'The ActiveDirectory module is not installed. Install RSAT first.'
    }
    Import-Module ActiveDirectory -ErrorAction Stop

    function New-RandomPassword {
        param([int]$Length = 16)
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
    foreach ($id in $Identity) {
        try {
            $user = Get-ADUser -Identity $id -Properties LockedOut, Enabled, badPwdCount, `
                lastBadPasswordAttempt, PasswordLastSet, EmailAddress -ErrorAction Stop
        }
        catch {
            Write-Warning "Account '$id' not found: $($_.Exception.Message)"
            continue
        }

        $before = [pscustomobject]@{
            LockedOut = $user.LockedOut
            Enabled   = $user.Enabled
            BadPwd    = $user.badPwdCount
        }

        $actions       = [System.Collections.Generic.List[string]]::new()
        $plainPassword = $null

        # --- Unlock ---
        if ($user.LockedOut) {
            if ($PSCmdlet.ShouldProcess($id, 'Unlock account')) {
                try {
                    Unlock-ADAccount -Identity $user.DistinguishedName -ErrorAction Stop
                    $actions.Add('Unlocked')
                }
                catch { Write-Warning "Unlock failed for '$id': $($_.Exception.Message)"; $actions.Add('Unlock failed') }
            }
        }
        else { $actions.Add('Was not locked') }

        # --- Reset password ---
        if ($ResetPassword) {
            $secure = $NewPassword
            if (-not $secure) {
                $plainPassword = New-RandomPassword
                $secure = ConvertTo-SecureString -String $plainPassword -AsPlainText -Force
            }

            if ($PSCmdlet.ShouldProcess($id, 'Reset password')) {
                try {
                    Set-ADAccountPassword -Identity $user.DistinguishedName -NewPassword $secure -Reset -ErrorAction Stop
                    $actions.Add('Password reset')

                    if ($ChangeAtNextLogon) {
                        Set-ADUser -Identity $user.DistinguishedName -ChangePasswordAtLogon $true -ErrorAction Stop
                        $actions.Add('Must change at next logon')
                    }
                }
                catch {
                    Write-Warning "Password reset failed for '$id': $($_.Exception.Message)"
                    $actions.Add('Password reset failed')
                    $plainPassword = $null
                }
            }
        }

        # --- Enable ---
        if ($EnableAccount -and -not $user.Enabled) {
            if ($PSCmdlet.ShouldProcess($id, 'Enable account')) {
                try {
                    Enable-ADAccount -Identity $user.DistinguishedName -ErrorAction Stop
                    $actions.Add('Enabled')
                }
                catch { Write-Warning "Enable failed for '$id': $($_.Exception.Message)" }
            }
        }

        $after = Get-ADUser -Identity $id -Properties LockedOut, Enabled -ErrorAction SilentlyContinue

        [pscustomobject]@{
            SamAccountName   = $user.SamAccountName
            Name             = $user.Name
            EmailAddress     = $user.EmailAddress
            WasLockedOut     = $before.LockedOut
            WasEnabled       = $before.Enabled
            BadPasswordCount = $before.BadPwd
            LastBadAttempt   = $user.lastBadPasswordAttempt
            NowLockedOut     = $after.LockedOut
            NowEnabled       = $after.Enabled
            NewPassword      = $plainPassword
            Actions          = ($actions -join '; ')
            ProcessedOn      = Get-Date
        }
    }
}
