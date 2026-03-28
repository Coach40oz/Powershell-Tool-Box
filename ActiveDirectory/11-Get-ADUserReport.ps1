<#
.SYNOPSIS
    Generates a report of Active Directory users with key attributes.
.DESCRIPTION
    Queries AD for user accounts and exports name, email, department, last logon, and account status.
.PARAMETER SearchBase
    Optional OU distinguished name to limit the search scope.
.EXAMPLE
    .\11-Get-ADUserReport.ps1
    .\11-Get-ADUserReport.ps1 -SearchBase "OU=Employees,DC=contoso,DC=com"
#>

param(
    [string]$SearchBase
)

$params = @{
    Filter     = '*'
    Properties = 'DisplayName','EmailAddress','Department','Title','LastLogonDate','Enabled','WhenCreated'
}
if ($SearchBase) { $params.SearchBase = $SearchBase }

Get-ADUser @params | Select-Object `
    SamAccountName,
    DisplayName,
    EmailAddress,
    Department,
    Title,
    Enabled,
    LastLogonDate,
    WhenCreated |
    Sort-Object Department, DisplayName
