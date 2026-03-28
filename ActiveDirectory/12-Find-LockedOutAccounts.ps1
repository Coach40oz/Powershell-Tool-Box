<#
.SYNOPSIS
    Finds all currently locked-out Active Directory accounts.
.DESCRIPTION
    Searches AD for locked accounts and shows the lockout time and source, helping quickly resolve access issues.
.EXAMPLE
    .\12-Find-LockedOutAccounts.ps1
#>

$lockedAccounts = Search-ADAccount -LockedOut -UsersOnly

if (-not $lockedAccounts) {
    Write-Host "No locked accounts found." -ForegroundColor Green
    return
}

Write-Host "Found $($lockedAccounts.Count) locked account(s):" -ForegroundColor Yellow

foreach ($account in $lockedAccounts) {
    $user = Get-ADUser -Identity $account.SamAccountName -Properties LockedOut, LockoutTime, DisplayName

    [PSCustomObject]@{
        Username    = $user.SamAccountName
        DisplayName = $user.DisplayName
        LockoutTime = [datetime]::FromFileTime($user.LockoutTime)
    }
}
