<#
.SYNOPSIS
    Reports which identity each service runs as and flags risky configurations.

.DESCRIPTION
    Service account sprawl is a real problem: domain accounts running services, passwords
    that never change, and unquoted service paths that allow privilege escalation. This
    script reports the account behind every service and flags the three issues worth fixing.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER ExcludeBuiltIn
    Skip services running as LocalSystem, LocalService or NetworkService.

.PARAMETER RiskyOnly
    Return only services flagged with an issue.

.EXAMPLE
    .\Get-ServiceAccountReport.ps1 -ExcludeBuiltIn

.EXAMPLE
    .\Get-ServiceAccountReport.ps1 -ComputerName (Get-Content .\servers.txt) -RiskyOnly |
        Export-Csv .\service-accounts.csv -NoTypeInformation

.NOTES
    Part of the PowerShell Tool Box. Unquoted service path detection follows the standard
    rule: a path containing a space, not wrapped in quotes, where Windows may execute an
    unintended binary.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$ExcludeBuiltIn,
    [switch]$RiskyOnly
)

begin {
    $builtInAccounts = @(
        'LocalSystem', 'NT AUTHORITY\LocalService', 'NT AUTHORITY\NetworkService'
        'NT AUTHORITY\SYSTEM', 'LocalService', 'NetworkService'
    )
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimArgs = @{ ClassName = 'Win32_Service'; ErrorAction = 'Stop' }
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimArgs.ComputerName = $computer
            }
            $services = Get-CimInstance @cimArgs
        }
        catch {
            Write-Warning "[$computer] Service query failed: $($_.Exception.Message)"
            continue
        }

        foreach ($service in $services) {
            $account = $service.StartName
            $isBuiltIn = $builtInAccounts -contains $account

            if ($ExcludeBuiltIn -and $isBuiltIn) { continue }

            # --- Unquoted service path check ---
            $path = $service.PathName
            $unquoted = $false
            if ($path -and -not $path.TrimStart().StartsWith('"')) {
                # Strip arguments, then see whether the executable path contains a space.
                $executable = if ($path -match '^(.+?\.exe)') { $Matches[1] } else { $path }
                $unquoted = $executable -match '\s'
            }

            # --- Managed service account? ---
            $isManaged = $account -and $account.EndsWith('$')

            # --- Domain account running a service ---
            $isDomainAccount = $account -and
                               -not $isBuiltIn -and
                               $account -match '\\' -and
                               $account -notmatch "^($computer|\.)\\" -and
                               -not $isManaged

            $issues = [System.Collections.Generic.List[string]]::new()
            if ($unquoted)        { $issues.Add('Unquoted service path with spaces - privilege escalation risk') }
            if ($isDomainAccount) { $issues.Add('Runs as a domain account - consider a group managed service account') }
            if ($account -eq 'LocalSystem' -and $service.StartMode -eq 'Auto' -and $service.PathName -like '*\Users\*') {
                $issues.Add('LocalSystem service running from a user profile path')
            }

            if ($RiskyOnly -and $issues.Count -eq 0) { continue }

            [pscustomobject]@{
                ComputerName   = $computer
                Name           = $service.Name
                DisplayName    = $service.DisplayName
                RunAsAccount   = $account
                AccountType    = if ($isBuiltIn)       { 'Built-in' }
                                 elseif ($isManaged)   { 'Managed service account' }
                                 elseif ($isDomainAccount) { 'Domain account' }
                                 elseif ($account)     { 'Local account' }
                                 else                  { 'Unknown' }
                State          = $service.State
                StartMode      = $service.StartMode
                PathName       = $path
                UnquotedPath   = $unquoted
                ProcessId      = $service.ProcessId
                Issues         = ($issues -join '; ')
                HasIssues      = ($issues.Count -gt 0)
                Description    = $service.Description
            }
        }
    }
}
