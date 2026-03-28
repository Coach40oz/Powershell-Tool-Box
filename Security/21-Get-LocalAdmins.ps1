<#
.SYNOPSIS
    Lists all members of the local Administrators group.
.DESCRIPTION
    Audits who has local admin access on the machine, including domain accounts.
.PARAMETER ComputerName
    One or more computers to check. Defaults to local machine.
.EXAMPLE
    .\21-Get-LocalAdmins.ps1
    .\21-Get-LocalAdmins.ps1 -ComputerName Server01, Server02
#>

param(
    [string[]]$ComputerName = $env:COMPUTERNAME
)

foreach ($computer in $ComputerName) {
    try {
        $members = Get-LocalGroupMember -Group "Administrators" -ErrorAction Stop

        foreach ($member in $members) {
            [PSCustomObject]@{
                Computer    = $computer
                Name        = $member.Name
                ObjectClass = $member.ObjectClass
                Source      = $member.PrincipalSource
            }
        }
    }
    catch {
        Write-Warning "Failed to query ${computer}: $_"
    }
}
