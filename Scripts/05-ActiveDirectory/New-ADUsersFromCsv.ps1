<#
.SYNOPSIS
    Bulk-creates Active Directory users from a CSV file.

.DESCRIPTION
    Validates the whole CSV before creating anything, so a typo in row 40 does not leave you
    with 39 half-provisioned accounts. Generates a random initial password per user unless
    one is supplied, optionally adds each user to groups, and writes a result log.

    Expected CSV columns (FirstName, LastName and SamAccountName are required):
      FirstName, LastName, SamAccountName, UserPrincipalName, EmailAddress,
      Title, Department, Manager, Office, Phone, Groups, Password

    Groups may hold several names separated by semicolons.

.PARAMETER CsvPath
    Path to the CSV file.

.PARAMETER TargetOU
    Distinguished name of the OU new accounts are created in.

.PARAMETER Domain
    UPN suffix, e.g. 'corp.local'. Used when UserPrincipalName is not supplied.

.PARAMETER ChangePasswordAtLogon
    Force a password change at first sign-in. Default on.

.PARAMETER LogPath
    CSV file to write the per-user results to, including generated passwords.

.PARAMETER ValidateOnly
    Check the CSV and report what would happen without creating anything.

.EXAMPLE
    .\New-ADUsersFromCsv.ps1 -CsvPath .\newstarters.csv -TargetOU 'OU=Staff,DC=corp,DC=local' -ValidateOnly

.EXAMPLE
    .\New-ADUsersFromCsv.ps1 -CsvPath .\newstarters.csv -TargetOU 'OU=Staff,DC=corp,DC=local' -Domain corp.local

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT) and rights
    to create user objects. The log file contains initial passwords: store it securely and
    delete it once the passwords have been distributed and changed.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$CsvPath,
    [Parameter(Mandatory)][string]$TargetOU,
    [string]$Domain,
    [bool]$ChangePasswordAtLogon = $true,
    [string]$LogPath,
    [switch]$ValidateOnly
)

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw 'The ActiveDirectory module is not installed. Install RSAT first.'
}
Import-Module ActiveDirectory -ErrorAction Stop

if (-not (Test-Path -LiteralPath $CsvPath)) { throw "CSV not found: $CsvPath" }
try { $null = Get-ADOrganizationalUnit -Identity $TargetOU -ErrorAction Stop }
catch { throw "Target OU not found or inaccessible: $TargetOU" }

if (-not $Domain) {
    $Domain = (Get-ADDomain).DNSRoot
    Write-Verbose "Using domain: $Domain"
}
if (-not $LogPath) {
    $LogPath = Join-Path (Split-Path -Path $CsvPath -Parent) ("adusers-result-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
}

function New-RandomPassword {
    param([int]$Length = 16)
    $upper   = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $lower   = 'abcdefghijkmnopqrstuvwxyz'
    $digits  = '23456789'
    $symbols = '!@#$%^&*-_=+'
    $all     = $upper + $lower + $digits + $symbols

    # Guarantee one of each class, then fill and shuffle.
    $chars = @(
        $upper[(Get-Random -Maximum $upper.Length)]
        $lower[(Get-Random -Maximum $lower.Length)]
        $digits[(Get-Random -Maximum $digits.Length)]
        $symbols[(Get-Random -Maximum $symbols.Length)]
    )
    $chars += 1..($Length - 4) | ForEach-Object { $all[(Get-Random -Maximum $all.Length)] }
    -join ($chars | Sort-Object { Get-Random })
}

$rows = Import-Csv -Path $CsvPath
Write-Host "Loaded $($rows.Count) row(s) from $CsvPath" -ForegroundColor Cyan

# --- Validation pass -----------------------------------------------------------
$problems = [System.Collections.Generic.List[string]]::new()
$seenSam  = [System.Collections.Generic.HashSet[string]]::new()
$rowNum   = 1

foreach ($row in $rows) {
    $rowNum++
    foreach ($required in 'FirstName', 'LastName', 'SamAccountName') {
        if (-not $row.$required) { $problems.Add("Row ${rowNum}: '$required' is empty.") }
    }
    if ($row.SamAccountName) {
        if ($row.SamAccountName.Length -gt 20) {
            $problems.Add("Row ${rowNum}: SamAccountName '$($row.SamAccountName)' exceeds 20 characters.")
        }
        if (-not $seenSam.Add($row.SamAccountName)) {
            $problems.Add("Row ${rowNum}: SamAccountName '$($row.SamAccountName)' is duplicated in the CSV.")
        }
        if (Get-ADUser -Filter "SamAccountName -eq '$($row.SamAccountName)'" -ErrorAction SilentlyContinue) {
            $problems.Add("Row ${rowNum}: SamAccountName '$($row.SamAccountName)' already exists in AD.")
        }
    }
    foreach ($groupName in ($row.Groups -split ';' | Where-Object { $_.Trim() })) {
        if (-not (Get-ADGroup -Filter "Name -eq '$($groupName.Trim())'" -ErrorAction SilentlyContinue)) {
            $problems.Add("Row ${rowNum}: group '$($groupName.Trim())' does not exist.")
        }
    }
}

if ($problems.Count) {
    Write-Warning "Validation found $($problems.Count) problem(s):"
    $problems | ForEach-Object { Write-Warning "  $_" }
    if (-not $ValidateOnly) {
        throw 'Aborting: fix the CSV and run again. Nothing was created.'
    }
}
else {
    Write-Host 'Validation passed.' -ForegroundColor Green
}

if ($ValidateOnly) {
    Write-Host 'Validation-only mode; no accounts were created.' -ForegroundColor Yellow
    return
}

# --- Creation pass -------------------------------------------------------------
$results = [System.Collections.Generic.List[object]]::new()

foreach ($row in $rows) {
    $displayName = "$($row.FirstName) $($row.LastName)"
    $upn = if ($row.UserPrincipalName) { $row.UserPrincipalName } else { "$($row.SamAccountName)@$Domain" }
    $password = if ($row.Password) { $row.Password } else { New-RandomPassword }

    if (-not $PSCmdlet.ShouldProcess($displayName, 'Create AD user')) { continue }

    try {
        $newUserArgs = @{
            Name                  = $displayName
            GivenName             = $row.FirstName
            Surname               = $row.LastName
            SamAccountName        = $row.SamAccountName
            UserPrincipalName     = $upn
            DisplayName           = $displayName
            Path                  = $TargetOU
            AccountPassword       = (ConvertTo-SecureString -String $password -AsPlainText -Force)
            Enabled               = $true
            ChangePasswordAtLogon = $ChangePasswordAtLogon
            ErrorAction           = 'Stop'
        }
        foreach ($map in @{ EmailAddress = 'EmailAddress'; Title = 'Title'; Department = 'Department'
                            Office = 'Office'; OfficePhone = 'Phone' }.GetEnumerator()) {
            if ($row.($map.Value)) { $newUserArgs[$map.Key] = $row.($map.Value) }
        }
        if ($row.Manager) {
            $mgr = Get-ADUser -Filter "SamAccountName -eq '$($row.Manager)'" -ErrorAction SilentlyContinue
            if ($mgr) { $newUserArgs.Manager = $mgr.DistinguishedName }
            else { Write-Warning "Manager '$($row.Manager)' not found for $($row.SamAccountName)." }
        }

        New-ADUser @newUserArgs

        $addedGroups = [System.Collections.Generic.List[string]]::new()
        foreach ($groupName in ($row.Groups -split ';' | Where-Object { $_.Trim() })) {
            try {
                Add-ADGroupMember -Identity $groupName.Trim() -Members $row.SamAccountName -ErrorAction Stop
                $addedGroups.Add($groupName.Trim())
            }
            catch { Write-Warning "Could not add $($row.SamAccountName) to '$groupName': $($_.Exception.Message)" }
        }

        $results.Add([pscustomobject]@{
            SamAccountName  = $row.SamAccountName
            DisplayName     = $displayName
            UserPrincipalName = $upn
            Status          = 'Created'
            InitialPassword = $password
            GroupsAdded     = ($addedGroups -join '; ')
            Error           = $null
        })
        Write-Host "Created: $displayName ($($row.SamAccountName))" -ForegroundColor Green
    }
    catch {
        $results.Add([pscustomobject]@{
            SamAccountName  = $row.SamAccountName
            DisplayName     = $displayName
            UserPrincipalName = $upn
            Status          = 'Failed'
            InitialPassword = $null
            GroupsAdded     = $null
            Error           = $_.Exception.Message
        })
        Write-Warning "Failed to create $displayName : $($_.Exception.Message)"
    }
}

$results | Export-Csv -Path $LogPath -NoTypeInformation
Write-Host "Results written to: $LogPath" -ForegroundColor Cyan
Write-Warning 'The results file contains initial passwords. Store it securely and delete it once passwords have been distributed.'

$results
