<#
.SYNOPSIS
    Adds or removes users from local groups across multiple computers.

.DESCRIPTION
    Bulk local group management, most often used for granting or revoking local admin
    rights. Verifies membership before and after, is safe to re-run, and warns loudly when
    it is about to grant administrative access.

.PARAMETER Identity
    Users or groups to add, e.g. 'CORP\jdoe', 'localuser', 'CORP\Helpdesk'.

.PARAMETER Group
    Local group to modify. Default 'Administrators'.

.PARAMETER ComputerName
    Computers to act on. Defaults to the local machine.

.PARAMETER Remove
    Remove the identities from the group rather than adding them.

.EXAMPLE
    .\Add-UserToLocalGroup.ps1 -Identity 'CORP\jdoe' -ComputerName PC01 -WhatIf

.EXAMPLE
    .\Add-UserToLocalGroup.ps1 -Identity 'CORP\OldVendor' -Group Administrators `
        -ComputerName (Get-Content .\pcs.txt) -Remove

.NOTES
    Part of the PowerShell Tool Box. Requires administrative access to each target.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory, Position = 0)][string[]]$Identity,
    [string]$Group = 'Administrators',
    [Parameter(ValueFromPipeline)][string[]]$ComputerName = $env:COMPUTERNAME,
    [switch]$Remove
)

begin {
    $privilegedGroups = @('Administrators', 'Backup Operators', 'Remote Desktop Users', 'Power Users')
    if (-not $Remove -and $privilegedGroups -contains $Group) {
        Write-Warning "You are about to grant membership of '$Group', which is a privileged local group."
    }
}

process {
    foreach ($computer in $ComputerName) {
        $isLocal = ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost')

        foreach ($account in $Identity) {

            $verb = if ($Remove) { 'Remove' } else { 'Add' }

            $work = {
                param($GroupName, $Account, $Removing)

                # Existing membership, so the operation is idempotent.
                $current = try {
                    Get-LocalGroupMember -Group $GroupName -ErrorAction Stop
                } catch {
                    throw "Could not read group '$GroupName': $($_.Exception.Message)"
                }

                $isMember = [bool]($current | Where-Object {
                    $_.Name -eq $Account -or ($_.Name -split '\\')[-1] -eq ($Account -split '\\')[-1]
                })

                $result = if ($Removing) {
                    if (-not $isMember) { 'Not a member; nothing to do' }
                    else {
                        Remove-LocalGroupMember -Group $GroupName -Member $Account -ErrorAction Stop
                        'Removed'
                    }
                }
                else {
                    if ($isMember) { 'Already a member' }
                    else {
                        Add-LocalGroupMember -Group $GroupName -Member $Account -ErrorAction Stop
                        'Added'
                    }
                }

                $after = try { Get-LocalGroupMember -Group $GroupName -ErrorAction Stop } catch { @() }
                $nowMember = [bool]($after | Where-Object {
                    $_.Name -eq $Account -or ($_.Name -split '\\')[-1] -eq ($Account -split '\\')[-1]
                })

                [pscustomobject]@{
                    WasMember   = $isMember
                    IsMember    = $nowMember
                    Result      = $result
                    MemberCount = @($after).Count
                }
            }

            if (-not $PSCmdlet.ShouldProcess("$computer\$Group", "$verb '$account'")) { continue }

            try {
                $outcome = if ($isLocal) {
                    & $work $Group $account $Remove.IsPresent
                }
                else {
                    Invoke-Command -ComputerName $computer -ScriptBlock $work `
                        -ArgumentList $Group, $account, $Remove.IsPresent -ErrorAction Stop
                }

                $colour = if ($outcome.Result -in 'Added', 'Removed') { 'Green' } else { 'DarkGray' }
                Write-Host "[$computer] $Group / $account : $($outcome.Result)" -ForegroundColor $colour

                [pscustomobject]@{
                    ComputerName = $computer
                    GroupName    = $Group
                    Identity     = $account
                    Operation    = $verb
                    WasMember    = $outcome.WasMember
                    IsMember     = $outcome.IsMember
                    Result       = $outcome.Result
                    Success      = $true
                    MemberCount  = $outcome.MemberCount
                    ProcessedOn  = Get-Date
                }
            }
            catch {
                Write-Warning "[$computer] $verb failed for '$account' on '$Group': $($_.Exception.Message)"
                [pscustomobject]@{
                    ComputerName = $computer
                    GroupName    = $Group
                    Identity     = $account
                    Operation    = $verb
                    WasMember    = $null
                    IsMember     = $null
                    Result       = "Failed: $($_.Exception.Message)"
                    Success      = $false
                    MemberCount  = $null
                    ProcessedOn  = Get-Date
                }
            }
        }
    }
}
