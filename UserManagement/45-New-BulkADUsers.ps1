<#
.SYNOPSIS
    Creates AD users in bulk from a CSV file.
.DESCRIPTION
    Reads a CSV with columns (FirstName, LastName, Username, Department, Title, Password)
    and creates AD user accounts with proper attributes.
.PARAMETER CsvPath
    Path to the CSV file.
.PARAMETER OUPath
    Target OU distinguished name for new accounts.
.EXAMPLE
    .\45-New-BulkADUsers.ps1 -CsvPath "C:\newusers.csv" -OUPath "OU=Employees,DC=contoso,DC=com"
#>

param(
    [Parameter(Mandatory)]
    [string]$CsvPath,

    [Parameter(Mandatory)]
    [string]$OUPath
)

if (-not (Test-Path $CsvPath)) {
    Write-Error "CSV file not found: $CsvPath"
    return
}

$users = Import-Csv -Path $CsvPath
$created = 0
$failed = 0

foreach ($user in $users) {
    $displayName = "$($user.FirstName) $($user.LastName)"
    $upn = "$($user.Username)@$((Get-ADDomain).DNSRoot)"

    try {
        $existingUser = Get-ADUser -Identity $user.Username -ErrorAction SilentlyContinue
        if ($existingUser) {
            Write-Warning "User '$($user.Username)' already exists. Skipping."
            $failed++
            continue
        }

        $securePassword = ConvertTo-SecureString $user.Password -AsPlainText -Force

        New-ADUser `
            -SamAccountName $user.Username `
            -UserPrincipalName $upn `
            -Name $displayName `
            -GivenName $user.FirstName `
            -Surname $user.LastName `
            -DisplayName $displayName `
            -Department $user.Department `
            -Title $user.Title `
            -Path $OUPath `
            -AccountPassword $securePassword `
            -ChangePasswordAtLogon $true `
            -Enabled $true `
            -ErrorAction Stop

        Write-Host "  Created: $displayName ($($user.Username))" -ForegroundColor Green
        $created++
    }
    catch {
        Write-Warning "  Failed to create '$($user.Username)': $_"
        $failed++
    }
}

Write-Host "`nSummary: $created created, $failed failed out of $($users.Count) total." -ForegroundColor Cyan
