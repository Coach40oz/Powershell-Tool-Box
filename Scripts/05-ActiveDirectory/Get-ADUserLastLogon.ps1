<#
.SYNOPSIS
    Determines a user's true last logon by querying every domain controller.

.DESCRIPTION
    lastLogon is not replicated between domain controllers, so the value on any single DC is
    only part of the picture. This script queries each DC and reports the newest timestamp,
    which is the only accurate answer to "when did they last sign in?". Also returns the
    replicated LastLogonTimestamp for comparison.

.PARAMETER Identity
    Users to check. Omit to check every enabled user (slow on large domains).

.PARAMETER SearchBase
    Distinguished name of an OU to limit an all-users query to.

.PARAMETER Server
    Specific domain controllers to query. Defaults to all DCs in the domain.

.EXAMPLE
    .\Get-ADUserLastLogon.ps1 -Identity jdoe

.EXAMPLE
    .\Get-ADUserLastLogon.ps1 -SearchBase 'OU=Contractors,DC=corp,DC=local' |
        Sort-Object TrueLastLogon

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT).
    Querying every DC for every user is expensive; scope it with -Identity or -SearchBase.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline, Position = 0)][string[]]$Identity,
    [string]$SearchBase,
    [string[]]$Server
)

begin {
    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw 'The ActiveDirectory module is not installed. Install RSAT first.'
    }
    Import-Module ActiveDirectory -ErrorAction Stop

    if (-not $Server) {
        $Server = (Get-ADDomainController -Filter * -ErrorAction Stop).HostName
        Write-Verbose "Querying $($Server.Count) domain controller(s): $($Server -join ', ')"
    }

    $collected = [System.Collections.Generic.List[string]]::new()
}

process {
    foreach ($id in $Identity) { $collected.Add($id) }
}

end {
    # Build the list of users to examine.
    $users = if ($collected.Count) {
        foreach ($id in $collected) {
            try { Get-ADUser -Identity $id -Properties LastLogonTimestamp, Enabled, whenCreated -ErrorAction Stop }
            catch { Write-Warning "User '$id' not found: $($_.Exception.Message)" }
        }
    }
    else {
        $searchArgs = @{
            Filter      = "Enabled -eq 'True'"
            Properties  = @('LastLogonTimestamp', 'Enabled', 'whenCreated')
            ErrorAction = 'Stop'
        }
        if ($SearchBase) { $searchArgs.SearchBase = $SearchBase }
        Get-ADUser @searchArgs
    }

    $userCount = @($users).Count
    Write-Verbose "Checking $userCount user(s) across $($Server.Count) DC(s)."

    $index = 0
    foreach ($user in $users) {
        $index++
        Write-Progress -Activity 'Querying domain controllers' -Status $user.SamAccountName `
            -PercentComplete (($index / [math]::Max($userCount, 1)) * 100)

        $newest    = $null
        $newestDc  = $null
        $perDc     = [System.Collections.Generic.List[string]]::new()

        foreach ($dc in $Server) {
            try {
                $record = Get-ADUser -Identity $user.DistinguishedName -Server $dc `
                    -Properties lastLogon -ErrorAction Stop

                $value = if ($record.lastLogon -and $record.lastLogon -gt 0) {
                    [datetime]::FromFileTime($record.lastLogon)
                } else { $null }

                $perDc.Add("{0}={1}" -f ($dc -split '\.')[0], $(if ($value) { $value.ToString('yyyy-MM-dd HH:mm') } else { 'never' }))

                if ($value -and (-not $newest -or $value -gt $newest)) {
                    $newest   = $value
                    $newestDc = $dc
                }
            }
            catch {
                Write-Verbose "DC '$dc' did not answer for $($user.SamAccountName): $($_.Exception.Message)"
                $perDc.Add("{0}=unreachable" -f ($dc -split '\.')[0])
            }
        }

        $replicated = if ($user.LastLogonTimestamp -and $user.LastLogonTimestamp -gt 0) {
            [datetime]::FromFileTime($user.LastLogonTimestamp)
        } else { $null }

        [pscustomobject]@{
            Name                  = $user.Name
            SamAccountName        = $user.SamAccountName
            Enabled               = $user.Enabled
            TrueLastLogon         = $newest
            DaysSinceLastLogon    = if ($newest) { [math]::Round(((Get-Date) - $newest).TotalDays, 1) } else { $null }
            SourceDC              = $newestDc
            ReplicatedTimestamp   = $replicated
            NeverLoggedOn         = ($null -eq $newest)
            Created               = $user.whenCreated
            PerDomainController   = ($perDc -join '; ')
        }
    }
    Write-Progress -Activity 'Querying domain controllers' -Completed
}
