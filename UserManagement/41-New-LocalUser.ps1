<#
.SYNOPSIS
    Creates a new local user account with configurable options.
.DESCRIPTION
    Simplifies local user creation with password setting, group membership, and account flags.
.PARAMETER Username
    Username for the new account.
.PARAMETER FullName
    Display name for the user.
.PARAMETER Groups
    Local groups to add the user to. Default "Users".
.PARAMETER MustChangePassword
    Force password change at next logon.
.EXAMPLE
    .\41-New-LocalUser.ps1 -Username "jdoe" -FullName "John Doe"
    .\41-New-LocalUser.ps1 -Username "admin2" -FullName "Backup Admin" -Groups "Administrators","Remote Desktop Users"
#>

#Requires -RunAsAdministrator

param(
    [Parameter(Mandatory)]
    [string]$Username,

    [Parameter(Mandatory)]
    [string]$FullName,

    [string[]]$Groups = @("Users"),
    [switch]$MustChangePassword
)

$existingUser = Get-LocalUser -Name $Username -ErrorAction SilentlyContinue
if ($existingUser) {
    Write-Warning "User '$Username' already exists."
    return
}

$password = Read-Host -Prompt "Enter password for $Username" -AsSecureString

$userParams = @{
    Name                 = $Username
    Password             = $password
    FullName             = $FullName
    PasswordNeverExpires = -not $MustChangePassword
    UserMayNotChangePassword = $false
    AccountNeverExpires  = $true
}

New-LocalUser @userParams | Out-Null

foreach ($group in $Groups) {
    try {
        Add-LocalGroupMember -Group $group -Member $Username -ErrorAction Stop
        Write-Host "  Added to group: $group" -ForegroundColor Green
    }
    catch {
        Write-Warning "  Failed to add to group '$group': $_"
    }
}

Write-Host "User '$Username' ($FullName) created successfully." -ForegroundColor Green
