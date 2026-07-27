<#
.SYNOPSIS
    Copies group memberships from one Active Directory user to another.

.DESCRIPTION
    The "make this new starter like that existing person" request, done safely. Shows the
    difference before applying, refuses to copy privileged groups unless you explicitly
    allow it, and can either add to the target's existing groups or mirror them exactly.

.PARAMETER SourceUser
    User to copy memberships from.

.PARAMETER TargetUser
    User (or users) to copy memberships to.

.PARAMETER Mirror
    Also remove groups the target has that the source does not, producing an exact match.

.PARAMETER IncludePrivileged
    Allow privileged groups (Domain Admins and similar) to be copied. Off by default.

.PARAMETER ExcludeGroup
    Group names to skip.

.EXAMPLE
    .\Copy-ADGroupMembership.ps1 -SourceUser jsmith -TargetUser newstarter -WhatIf

.EXAMPLE
    .\Copy-ADGroupMembership.ps1 -SourceUser jsmith -TargetUser newstarter -ExcludeGroup 'VPN Users'

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT).
    Copying entitlements between people is exactly how permission creep starts; review the
    preview output rather than approving it blind.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$SourceUser,
    [Parameter(Mandatory)][string[]]$TargetUser,
    [switch]$Mirror,
    [switch]$IncludePrivileged,
    [string[]]$ExcludeGroup
)

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw 'The ActiveDirectory module is not installed. Install RSAT first.'
}
Import-Module ActiveDirectory -ErrorAction Stop

$privilegedGroups = @(
    'Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators'
    'Account Operators', 'Backup Operators', 'Server Operators', 'Print Operators'
    'DnsAdmins', 'Group Policy Creator Owners', 'Cert Publishers'
)

try {
    $source = Get-ADUser -Identity $SourceUser -Properties MemberOf -ErrorAction Stop
}
catch {
    throw "Source user '$SourceUser' not found: $($_.Exception.Message)"
}

$sourceGroups = foreach ($dn in $source.MemberOf) {
    try { Get-ADGroup -Identity $dn -ErrorAction Stop } catch { $null }
}
$sourceGroups = $sourceGroups | Where-Object { $_ }

Write-Host "Source '$($source.Name)' is a member of $($sourceGroups.Count) group(s)." -ForegroundColor Cyan

foreach ($targetName in $TargetUser) {
    try {
        $target = Get-ADUser -Identity $targetName -Properties MemberOf -ErrorAction Stop
    }
    catch {
        Write-Warning "Target user '$targetName' not found: $($_.Exception.Message)"
        continue
    }

    $targetGroupDns = @($target.MemberOf)

    foreach ($group in $sourceGroups) {
        $isPrivileged = $privilegedGroups -contains $group.Name
        $alreadyMember = $targetGroupDns -contains $group.DistinguishedName

        $decision = if ($ExcludeGroup -contains $group.Name)        { 'Skipped (excluded)' }
                    elseif ($isPrivileged -and -not $IncludePrivileged) { 'Skipped (privileged group)' }
                    elseif ($alreadyMember)                          { 'Skipped (already a member)' }
                    else                                             { 'Add' }

        if ($decision -eq 'Add') {
            if ($PSCmdlet.ShouldProcess("$($target.Name) -> $($group.Name)", 'Add group membership')) {
                try {
                    Add-ADGroupMember -Identity $group.DistinguishedName -Members $target.DistinguishedName -ErrorAction Stop
                    $decision = 'Added'
                }
                catch {
                    Write-Warning "Could not add $($target.Name) to '$($group.Name)': $($_.Exception.Message)"
                    $decision = "Failed: $($_.Exception.Message)"
                }
            }
            else { $decision = 'WhatIf' }
        }

        [pscustomobject]@{
            TargetUser  = $target.SamAccountName
            GroupName   = $group.Name
            GroupScope  = $group.GroupScope
            Privileged  = $isPrivileged
            Direction   = 'Copy from source'
            Result      = $decision
        }
    }

    # --- Mirror mode: strip the extras -----------------------------------------
    if ($Mirror) {
        $sourceDns = $sourceGroups.DistinguishedName
        foreach ($dn in $targetGroupDns) {
            if ($sourceDns -contains $dn) { continue }

            $group = try { Get-ADGroup -Identity $dn -ErrorAction Stop } catch { continue }
            $isPrivileged = $privilegedGroups -contains $group.Name

            if ($isPrivileged -and -not $IncludePrivileged) {
                [pscustomobject]@{
                    TargetUser = $target.SamAccountName
                    GroupName  = $group.Name
                    GroupScope = $group.GroupScope
                    Privileged = $true
                    Direction  = 'Remove extra'
                    Result     = 'Skipped (privileged group)'
                }
                continue
            }

            $result = 'Remove'
            if ($PSCmdlet.ShouldProcess("$($target.Name) -> $($group.Name)", 'Remove group membership')) {
                try {
                    Remove-ADGroupMember -Identity $dn -Members $target.DistinguishedName -Confirm:$false -ErrorAction Stop
                    $result = 'Removed'
                }
                catch {
                    Write-Warning "Could not remove $($target.Name) from '$($group.Name)': $($_.Exception.Message)"
                    $result = "Failed: $($_.Exception.Message)"
                }
            }
            else { $result = 'WhatIf' }

            [pscustomobject]@{
                TargetUser = $target.SamAccountName
                GroupName  = $group.Name
                GroupScope = $group.GroupScope
                Privileged = $isPrivileged
                Direction  = 'Remove extra'
                Result     = $result
            }
        }
    }
}
