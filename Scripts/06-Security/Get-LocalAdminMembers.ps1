<#
.SYNOPSIS
    Audits the members of the local Administrators group across computers.

.DESCRIPTION
    Local admin sprawl is one of the highest-value things to audit and one of the least
    often checked. This script enumerates the local Administrators group on each target,
    classifies members as local, domain user, domain group or orphaned SID, and flags
    entries that are not on your approved list.

.PARAMETER ComputerName
    Computers to audit. Defaults to the local machine.

.PARAMETER GroupName
    Local group to audit. Default 'Administrators'.

.PARAMETER ApprovedMember
    Names that are expected, e.g. 'CORP\Domain Admins','Administrator'. Anything else is
    flagged as unexpected.

.PARAMETER UnexpectedOnly
    Return only members that are not on the approved list.

.EXAMPLE
    .\Get-LocalAdminMembers.ps1

.EXAMPLE
    .\Get-LocalAdminMembers.ps1 -ComputerName (Get-Content .\pcs.txt) `
        -ApprovedMember 'CORP\Domain Admins','CORP\Workstation Admins','Administrator' -UnexpectedOnly

.NOTES
    Part of the PowerShell Tool Box. Requires administrative access to each target.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [string]$GroupName = 'Administrators',
    [string[]]$ApprovedMember,
    [switch]$UnexpectedOnly
)

process {
    foreach ($computer in $ComputerName) {

        $members = $null
        $method  = $null

        # Preferred: the LocalAccounts module (Windows 10 / Server 2016+).
        if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
            try {
                $members = Get-LocalGroupMember -Group $GroupName -ErrorAction Stop
                $method  = 'LocalAccounts'
            }
            catch { Write-Verbose "Get-LocalGroupMember failed: $($_.Exception.Message)" }
        }

        # Fallback: ADSI works remotely and on older builds.
        if (-not $members) {
            try {
                $group = [ADSI]"WinNT://$computer/$GroupName,group"
                $rawMembers = @($group.psbase.Invoke('Members'))
                $members = foreach ($m in $rawMembers) {
                    $path = $m.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $m, $null)
                    $name = $m.GetType().InvokeMember('Name', 'GetProperty', $null, $m, $null)
                    $class= $m.GetType().InvokeMember('Class', 'GetProperty', $null, $m, $null)

                    # WinNT://DOMAIN/user  -> DOMAIN\user
                    $trimmed = $path -replace '^WinNT://', ''
                    $account = ($trimmed -split '/') -join '\'

                    [pscustomobject]@{
                        Name        = $account
                        ObjectClass = $class
                        PrincipalSource = if ($trimmed -like "$computer/*") { 'Local' } else { 'Domain' }
                        SID         = $null
                    }
                }
                $method = 'ADSI'
            }
            catch {
                Write-Warning "[$computer] Could not enumerate '$GroupName': $($_.Exception.Message)"
                continue
            }
        }

        foreach ($member in $members) {
            $name = $member.Name
            $isOrphan = $name -match 'S-1-[0-9-]{8,}'

            $approved = if ($ApprovedMember) {
                [bool]($ApprovedMember | Where-Object { $name -like $_ -or $name -like "*\$_" })
            } else { $null }

            if ($UnexpectedOnly -and $approved) { continue }

            [pscustomobject]@{
                ComputerName    = $computer
                GroupName       = $GroupName
                MemberName      = $name
                ObjectClass     = $member.ObjectClass
                PrincipalSource = $member.PrincipalSource
                SID             = $member.SID
                Orphaned        = $isOrphan
                Approved        = $approved
                Risk            = if ($isOrphan) { 'Orphaned SID - account deleted, remove this entry' }
                                  elseif ($approved -eq $false) { 'Not on the approved list - investigate' }
                                  else { 'OK' }
                Method          = $method
                CheckedOn       = Get-Date
            }
        }
    }
}
