<#
.SYNOPSIS
    Summarises security-relevant events: account changes, privilege use, log clearing.

.DESCRIPTION
    Watching for failed logons alone misses the interesting events. This script reports the
    audit trail that matters after an incident: accounts created or deleted, group membership
    changes, privilege escalation, audit policy changes and security log clearing.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER Days
    How far back to search. Default 7.

.PARAMETER EventCategory
    Limit to specific categories.

.PARAMETER MaxEvents
    Cap on events read per computer. Default 2000.

.EXAMPLE
    .\Get-SecurityEventSummary.ps1 -Days 30

.EXAMPLE
    .\Get-SecurityEventSummary.ps1 -EventCategory AccountManagement,LogCleared |
        Sort-Object TimeCreated -Descending

.NOTES
    Part of the PowerShell Tool Box. Requires log read rights and appropriate audit
    policies enabled. Defensive monitoring use.
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [ValidateRange(1, 365)][int]$Days = 7,
    [ValidateSet('AccountManagement', 'GroupChanges', 'PrivilegeUse', 'PolicyChange', 'LogCleared', 'ServiceInstall')]
    [string[]]$EventCategory,
    [int]$MaxEvents = 2000
)

$eventCatalog = @{
    4720 = @{ Category = 'AccountManagement'; Description = 'User account created';            Severity = 'High'   }
    4722 = @{ Category = 'AccountManagement'; Description = 'User account enabled';            Severity = 'Medium' }
    4723 = @{ Category = 'AccountManagement'; Description = 'Password change attempted';       Severity = 'Low'    }
    4724 = @{ Category = 'AccountManagement'; Description = 'Password reset by admin';         Severity = 'Medium' }
    4725 = @{ Category = 'AccountManagement'; Description = 'User account disabled';           Severity = 'Medium' }
    4726 = @{ Category = 'AccountManagement'; Description = 'User account deleted';            Severity = 'High'   }
    4738 = @{ Category = 'AccountManagement'; Description = 'User account changed';            Severity = 'Low'    }
    4740 = @{ Category = 'AccountManagement'; Description = 'Account locked out';              Severity = 'Medium' }
    4767 = @{ Category = 'AccountManagement'; Description = 'Account unlocked';                Severity = 'Low'    }

    4728 = @{ Category = 'GroupChanges';      Description = 'Member added to global group';    Severity = 'High'   }
    4729 = @{ Category = 'GroupChanges';      Description = 'Member removed from global group';Severity = 'Medium' }
    4732 = @{ Category = 'GroupChanges';      Description = 'Member added to local group';     Severity = 'High'   }
    4733 = @{ Category = 'GroupChanges';      Description = 'Member removed from local group'; Severity = 'Medium' }
    4756 = @{ Category = 'GroupChanges';      Description = 'Member added to universal group'; Severity = 'High'   }

    4672 = @{ Category = 'PrivilegeUse';      Description = 'Special privileges assigned';     Severity = 'Low'    }
    4673 = @{ Category = 'PrivilegeUse';      Description = 'Privileged service called';       Severity = 'Low'    }

    4719 = @{ Category = 'PolicyChange';      Description = 'System audit policy changed';     Severity = 'High'   }
    4739 = @{ Category = 'PolicyChange';      Description = 'Domain policy changed';           Severity = 'High'   }
    4907 = @{ Category = 'PolicyChange';      Description = 'Auditing settings on object changed'; Severity = 'Medium' }

    1102 = @{ Category = 'LogCleared';        Description = 'SECURITY LOG CLEARED';            Severity = 'Critical' }
    104  = @{ Category = 'LogCleared';        Description = 'Event log cleared';               Severity = 'High'   }

    4697 = @{ Category = 'ServiceInstall';    Description = 'Service installed';               Severity = 'High'   }
    7045 = @{ Category = 'ServiceInstall';    Description = 'New service installed (System log)'; Severity = 'High' }
}

$wantedIds = if ($EventCategory) {
    $eventCatalog.GetEnumerator() | Where-Object { $EventCategory -contains $_.Value.Category } | ForEach-Object { $_.Key }
} else {
    $eventCatalog.Keys
}

$securityIds = @($wantedIds | Where-Object { $_ -ne 7045 -and $_ -ne 104 })
$systemIds   = @($wantedIds | Where-Object { $_ -eq 7045 })

foreach ($computer in $ComputerName) {

    $queries = @()
    if ($securityIds) { $queries += @{ LogName = 'Security'; Id = $securityIds } }
    if ($systemIds)   { $queries += @{ LogName = 'System';   Id = $systemIds   } }

    foreach ($query in $queries) {
        $filter = $query.Clone()
        $filter.StartTime = (Get-Date).AddDays(-$Days)

        $winEventArgs = @{
            FilterHashtable = $filter
            MaxEvents       = $MaxEvents
            ErrorAction     = 'Stop'
        }
        if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
            $winEventArgs.ComputerName = $computer
        }

        try {
            $events = Get-WinEvent @winEventArgs
        }
        catch {
            if ($_.Exception.Message -notmatch 'No events were found') {
                Write-Warning "[$computer] Could not read the $($query.LogName) log: $($_.Exception.Message)"
            }
            continue
        }

        foreach ($logEvent in $events) {
            $meta = $eventCatalog[[int]$logEvent.Id]

            $subject = $null
            $target  = $null
            try {
                $xml = [xml]$logEvent.ToXml()
                $data = @{}
                foreach ($item in $xml.Event.EventData.Data) { $data[$item.Name] = $item.'#text' }
                $subject = $data['SubjectUserName']
                $target  = if ($data['TargetUserName']) { $data['TargetUserName'] }
                           elseif ($data['MemberName'])  { ($data['MemberName'] -split ',')[0] -replace 'CN=', '' }
                           elseif ($data['ServiceName']) { $data['ServiceName'] }
                           else { $null }
            }
            catch { }

            [pscustomobject]@{
                ComputerName = $computer
                TimeCreated  = $logEvent.TimeCreated
                EventId      = $logEvent.Id
                Category     = $meta.Category
                Description  = $meta.Description
                Severity     = $meta.Severity
                PerformedBy  = $subject
                TargetObject = $target
                LogName      = $query.LogName
                Message      = ($logEvent.Message -split "`n")[0].Trim()
            }
        }
    }
}
