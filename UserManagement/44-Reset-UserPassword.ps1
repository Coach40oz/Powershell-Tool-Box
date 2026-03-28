<#
.SYNOPSIS
    Resets an AD user's password and optionally unlocks the account.
.DESCRIPTION
    Provides a safe, logged way to reset passwords with options to force change at next logon.
.PARAMETER Username
    The AD username to reset.
.PARAMETER Unlock
    Also unlock the account if locked.
.PARAMETER MustChangeAtLogon
    Force the user to change password at next logon. Default $true.
.EXAMPLE
    .\44-Reset-UserPassword.ps1 -Username "jsmith" -Unlock
#>

param(
    [Parameter(Mandatory)]
    [string]$Username,

    [switch]$Unlock,
    [bool]$MustChangeAtLogon = $true
)

$user = Get-ADUser -Identity $Username -Properties LockedOut, DisplayName -ErrorAction Stop

Write-Host "Resetting password for: $($user.DisplayName) ($Username)" -ForegroundColor Cyan

$newPassword = Read-Host -Prompt "Enter new password" -AsSecureString

Set-ADAccountPassword -Identity $Username -NewPassword $newPassword -Reset -ErrorAction Stop
Write-Host "  Password reset successfully." -ForegroundColor Green

if ($MustChangeAtLogon) {
    Set-ADUser -Identity $Username -ChangePasswordAtLogon $true
    Write-Host "  User must change password at next logon." -ForegroundColor Yellow
}

if ($Unlock -and $user.LockedOut) {
    Unlock-ADAccount -Identity $Username
    Write-Host "  Account unlocked." -ForegroundColor Green
}

Write-Host "Done." -ForegroundColor Green
