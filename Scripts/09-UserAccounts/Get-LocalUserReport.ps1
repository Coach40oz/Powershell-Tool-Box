<#
.SYNOPSIS
    Reports local user accounts with password age, last logon and group membership.

.DESCRIPTION
    Local accounts are easy to forget about and are a common weak point: enabled accounts
    nobody uses, passwords that never expire, and accounts sitting in Administrators. This
    script surfaces all of that in one table.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER EnabledOnly
    Only report enabled accounts.

.PARAMETER IncludeGroups
    Resolve each account's local group memberships. Slower.

.PARAMETER StaleAfterDays
    Flag accounts with no logon in this many days. Default 90.

.EXAMPLE
    .\Get-LocalUserReport.ps1 -EnabledOnly -IncludeGroups

.EXAMPLE
    .\Get-LocalUserReport.ps1 -ComputerName (Get-Content .\pcs.txt) |
        Where-Object { $_.Enabled -and $_.PasswordNeverExpires }

.NOTES
    Part of the PowerShell Tool Box. Requires administrative access to each target.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$EnabledOnly,
    [switch]$IncludeGroups,
    [int]$StaleAfterDays = 90
)

begin {
    $collect = {
        param($WithGroups, $StaleDays)

        # Build a lookup of which local groups each account belongs to.
        $groupMap = @{}
        if ($WithGroups) {
            foreach ($group in (Get-LocalGroup -ErrorAction SilentlyContinue)) {
                try {
                    foreach ($member in (Get-LocalGroupMember -Group $group.Name -ErrorAction Stop)) {
                        $name = ($member.Name -split '\\')[-1]
                        if (-not $groupMap.ContainsKey($name)) {
                            $groupMap[$name] = [System.Collections.Generic.List[string]]::new()
                        }
                        $groupMap[$name].Add($group.Name)
                    }
                }
                catch { }
            }
        }

        foreach ($user in (Get-LocalUser -ErrorAction SilentlyContinue)) {
            $passwordAge = if ($user.PasswordLastSet) {
                [math]::Round(((Get-Date) - $user.PasswordLastSet).TotalDays, 0)
            } else { $null }

            $daysSinceLogon = if ($user.LastLogon) {
                [math]::Round(((Get-Date) - $user.LastLogon).TotalDays, 0)
            } else { $null }

            $groups = if ($WithGroups -and $groupMap.ContainsKey($user.Name)) {
                ($groupMap[$user.Name] -join ', ')
            } else { $null }

            $concerns = [System.Collections.Generic.List[string]]::new()
            if ($user.Enabled -and $user.PasswordNeverExpires)          { $concerns.Add('Password never expires') }
            if ($user.Enabled -and -not $user.PasswordLastSet)          { $concerns.Add('Password has never been set') }
            if ($user.Enabled -and $daysSinceLogon -gt $StaleDays)      { $concerns.Add("No logon in $daysSinceLogon days") }
            if ($user.Enabled -and -not $user.LastLogon)                { $concerns.Add('Never logged on') }
            if ($groups -and $groups -match 'Administrators')           { $concerns.Add('Member of Administrators') }
            if ($user.Enabled -and $user.Name -eq 'Guest')              { $concerns.Add('Guest account is enabled') }

            [pscustomobject]@{
                ComputerName         = $env:COMPUTERNAME
                Name                 = $user.Name
                FullName             = $user.FullName
                Description          = $user.Description
                Enabled              = $user.Enabled
                LastLogon            = $user.LastLogon
                DaysSinceLogon       = $daysSinceLogon
                PasswordLastSet      = $user.PasswordLastSet
                PasswordAgeDays      = $passwordAge
                PasswordExpires      = $user.PasswordExpires
                PasswordNeverExpires = ($null -eq $user.PasswordExpires -and $null -ne $user.PasswordLastSet)
                PasswordRequired     = $user.PasswordRequired
                UserMayChangePassword= $user.UserMayChangePassword
                AccountExpires       = $user.AccountExpires
                PrincipalSource      = $user.PrincipalSource
                Groups               = $groups
                SID                  = $user.SID.Value
                Concerns             = ($concerns -join '; ')
                NeedsReview          = ($concerns.Count -gt 0)
            }
        }
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $results = if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
                & $collect $IncludeGroups.IsPresent $StaleAfterDays
            }
            else {
                Invoke-Command -ComputerName $computer -ScriptBlock $collect `
                    -ArgumentList $IncludeGroups.IsPresent, $StaleAfterDays -ErrorAction Stop
            }

            if ($EnabledOnly) { $results | Where-Object Enabled }
            else { $results }
        }
        catch {
            Write-Warning "[$computer] Local user query failed: $($_.Exception.Message)"
        }
    }
}
