<#
.SYNOPSIS
    Reports Active Directory group membership, expanding nested groups.

.DESCRIPTION
    Answers both directions of the question: who is in this group (including through nested
    groups), and what groups is this user in. Nested expansion is done with a visited set so
    circular group references cannot cause an infinite loop.

.PARAMETER GroupName
    Groups to report on. Wildcards supported.

.PARAMETER UserName
    Report the group memberships of these users instead.

.PARAMETER Recursive
    Expand nested group members. Default on for group queries.

.PARAMETER PrivilegedOnly
    Only report the built-in privileged groups (Domain Admins, Enterprise Admins, etc).

.EXAMPLE
    .\Get-ADGroupMembershipReport.ps1 -PrivilegedOnly

.EXAMPLE
    .\Get-ADGroupMembershipReport.ps1 -GroupName 'Finance*'

.EXAMPLE
    .\Get-ADGroupMembershipReport.ps1 -UserName jdoe

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT).
#>
[CmdletBinding(DefaultParameterSetName = 'ByGroup')]
param(
    [Parameter(ParameterSetName = 'ByGroup', Position = 0)][string[]]$GroupName,
    [Parameter(ParameterSetName = 'ByUser', Mandatory)][string[]]$UserName,
    [Parameter(ParameterSetName = 'ByGroup')][bool]$Recursive = $true,
    [Parameter(ParameterSetName = 'ByGroup')][switch]$PrivilegedOnly
)

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw 'The ActiveDirectory module is not installed. Install RSAT first.'
}
Import-Module ActiveDirectory -ErrorAction Stop

$privilegedGroups = @(
    'Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators'
    'Account Operators', 'Backup Operators', 'Server Operators', 'Print Operators'
    'DnsAdmins', 'Group Policy Creator Owners'
)

function Expand-GroupMember {
    param(
        [string]$Identity,
        [string]$RootGroup,
        [System.Collections.Generic.HashSet[string]]$Visited,
        [int]$Depth = 0
    )

    if ($Depth -gt 20) {
        Write-Warning "Nesting deeper than 20 levels under '$RootGroup'; stopping."
        return
    }

    try { $members = Get-ADGroupMember -Identity $Identity -ErrorAction Stop }
    catch {
        Write-Warning "Could not enumerate '$Identity': $($_.Exception.Message)"
        return
    }

    foreach ($member in $members) {
        if (-not $Visited.Add($member.distinguishedName)) { continue }

        if ($member.objectClass -eq 'group' -and $Recursive) {
            [pscustomobject]@{
                GroupName      = $RootGroup
                MemberName     = $member.Name
                SamAccountName = $member.SamAccountName
                MemberType     = 'Group (expanded below)'
                Enabled        = $null
                NestingDepth   = $Depth
                Direct         = ($Depth -eq 0)
                DistinguishedName = $member.distinguishedName
            }
            Expand-GroupMember -Identity $member.distinguishedName -RootGroup $RootGroup -Visited $Visited -Depth ($Depth + 1)
        }
        else {
            $enabled = if ($member.objectClass -eq 'user') {
                try { (Get-ADUser -Identity $member.distinguishedName -Properties Enabled).Enabled } catch { $null }
            } else { $null }

            [pscustomobject]@{
                GroupName      = $RootGroup
                MemberName     = $member.Name
                SamAccountName = $member.SamAccountName
                MemberType     = $member.objectClass
                Enabled        = $enabled
                NestingDepth   = $Depth
                Direct         = ($Depth -eq 0)
                DistinguishedName = $member.distinguishedName
            }
        }
    }
}

switch ($PSCmdlet.ParameterSetName) {

    'ByUser' {
        foreach ($u in $UserName) {
            try {
                $user = Get-ADUser -Identity $u -Properties MemberOf, Enabled -ErrorAction Stop
            }
            catch {
                Write-Warning "User '$u' not found: $($_.Exception.Message)"
                continue
            }

            # Token groups gives the full transitive set including primary group.
            $allGroups = try {
                (Get-ADUser -Identity $u -Properties TokenGroups).TokenGroups |
                    ForEach-Object { (Get-ADGroup -Identity $_ -ErrorAction SilentlyContinue) } |
                    Where-Object { $_ }
            } catch { @() }

            $directDns = @($user.MemberOf)

            foreach ($group in $allGroups) {
                [pscustomobject]@{
                    UserName       = $user.Name
                    SamAccountName = $user.SamAccountName
                    GroupName      = $group.Name
                    GroupScope     = $group.GroupScope
                    GroupCategory  = $group.GroupCategory
                    Direct         = ($directDns -contains $group.DistinguishedName)
                    Privileged     = ($privilegedGroups -contains $group.Name)
                    DistinguishedName = $group.DistinguishedName
                }
            }
        }
    }

    'ByGroup' {
        $groups = if ($PrivilegedOnly) {
            $privilegedGroups | ForEach-Object {
                try { Get-ADGroup -Identity $_ -ErrorAction Stop } catch { $null }
            } | Where-Object { $_ }
        }
        elseif ($GroupName) {
            $GroupName | ForEach-Object {
                Get-ADGroup -Filter "Name -like '$_'" -ErrorAction SilentlyContinue
            }
        }
        else {
            throw 'Specify -GroupName, -UserName or -PrivilegedOnly.'
        }

        foreach ($group in $groups) {
            Write-Verbose "Expanding group: $($group.Name)"
            $visited = [System.Collections.Generic.HashSet[string]]::new()
            Expand-GroupMember -Identity $group.DistinguishedName -RootGroup $group.Name -Visited $visited
        }
    }
}
