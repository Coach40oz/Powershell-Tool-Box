<#
.SYNOPSIS
    Lists all groups a user belongs to, or all members of a group.
.DESCRIPTION
    Bidirectional group lookup: provide a username to see their groups, or a group name to see its members.
.PARAMETER Username
    AD username to look up group memberships for.
.PARAMETER GroupName
    AD group name to list members of.
.EXAMPLE
    .\14-Get-GroupMembership.ps1 -Username "jsmith"
    .\14-Get-GroupMembership.ps1 -GroupName "Domain Admins"
#>

param(
    [Parameter(ParameterSetName='User')]
    [string]$Username,

    [Parameter(ParameterSetName='Group')]
    [string]$GroupName
)

if ($Username) {
    Write-Host "Groups for user: $Username" -ForegroundColor Cyan
    Get-ADUser -Identity $Username -Properties MemberOf |
        Select-Object -ExpandProperty MemberOf |
        ForEach-Object { Get-ADGroup -Identity $_ } |
        Select-Object Name, GroupScope, GroupCategory |
        Sort-Object Name |
        Format-Table -AutoSize
}
elseif ($GroupName) {
    Write-Host "Members of group: $GroupName" -ForegroundColor Cyan
    Get-ADGroupMember -Identity $GroupName -Recursive |
        Select-Object Name, SamAccountName, ObjectClass |
        Sort-Object Name |
        Format-Table -AutoSize
}
else {
    Write-Warning "Please provide either -Username or -GroupName."
}
