<#
.SYNOPSIS
    Reports Windows Firewall profile state and rules, highlighting risky configurations.

.DESCRIPTION
    Shows whether each profile is enabled and what the default actions are, then lists rules
    with their ports, programs and scope. Flags the combinations worth a second look: any
    inbound Allow from any address on a sensitive port, and disabled profiles.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER Direction
    Inbound, Outbound or Both. Default Inbound.

.PARAMETER EnabledOnly
    Only report rules that are enabled. Default on.

.PARAMETER RiskyOnly
    Only report rules flagged as risky.

.EXAMPLE
    .\Get-FirewallRuleReport.ps1 -RiskyOnly

.EXAMPLE
    .\Get-FirewallRuleReport.ps1 -ComputerName SRV01 -Direction Both |
        Export-Csv .\firewall.csv -NoTypeInformation

.NOTES
    Part of the PowerShell Tool Box. Requires the NetSecurity module and elevation.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [ValidateSet('Inbound', 'Outbound', 'Both')][string]$Direction = 'Inbound',
    [bool]$EnabledOnly = $true,
    [switch]$RiskyOnly
)

begin {
    # Ports where an unrestricted inbound allow is usually a mistake.
    $sensitivePorts = @{
        '21'   = 'FTP'
        '22'   = 'SSH'
        '23'   = 'Telnet (cleartext)'
        '135'  = 'RPC endpoint mapper'
        '139'  = 'NetBIOS session'
        '445'  = 'SMB'
        '1433' = 'SQL Server'
        '3306' = 'MySQL'
        '3389' = 'RDP'
        '5432' = 'PostgreSQL'
        '5985' = 'WinRM HTTP'
        '5986' = 'WinRM HTTPS'
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimSession = $null
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimSession = New-CimSession -ComputerName $computer -ErrorAction Stop
            }
            $common = @{ ErrorAction = 'Stop' }
            if ($cimSession) { $common.CimSession = $cimSession }

            # --- Profile state ---
            foreach ($profileState in (Get-NetFirewallProfile @common)) {
                [pscustomobject]@{
                    ComputerName    = $computer
                    RecordType      = 'Profile'
                    Name            = $profileState.Name
                    Enabled         = $profileState.Enabled
                    Direction       = $null
                    Action          = "In: $($profileState.DefaultInboundAction), Out: $($profileState.DefaultOutboundAction)"
                    Protocol        = $null
                    LocalPort       = $null
                    RemoteAddress   = $null
                    Program         = $null
                    Profile         = $profileState.Name
                    Risky           = ($profileState.Enabled -eq $false)
                    Note            = if ($profileState.Enabled) { 'Profile enabled' } else { 'PROFILE DISABLED - no filtering on this network type' }
                }
            }

            # --- Rules ---
            $ruleArgs = $common.Clone()
            if ($EnabledOnly) { $ruleArgs.Enabled = 'True' }
            if ($Direction -ne 'Both') { $ruleArgs.Direction = $Direction }

            $rules = Get-NetFirewallRule @ruleArgs | Where-Object Action -eq 'Allow'

            # Fetch filters once; per-rule lookups are far slower.
            $portFilters    = Get-NetFirewallPortFilter @common
            $addressFilters = Get-NetFirewallAddressFilter @common
            $appFilters     = Get-NetFirewallApplicationFilter @common

            $portMap = @{}; $portFilters    | ForEach-Object { $portMap[$_.InstanceID] = $_ }
            $addrMap = @{}; $addressFilters | ForEach-Object { $addrMap[$_.InstanceID] = $_ }
            $appMap  = @{}; $appFilters     | ForEach-Object { $appMap[$_.InstanceID]  = $_ }

            foreach ($rule in $rules) {
                $port = $portMap[$rule.InstanceID]
                $addr = $addrMap[$rule.InstanceID]
                $app  = $appMap[$rule.InstanceID]

                $localPorts    = ($port.LocalPort   -join ', ')
                $remoteAddress = ($addr.RemoteAddress -join ', ')

                $openToAny = $remoteAddress -in 'Any', '*' -or -not $remoteAddress
                $sensitiveHit = $sensitivePorts.Keys | Where-Object { ($port.LocalPort) -contains $_ }

                $risky = ($rule.Direction -eq 'Inbound' -and $openToAny -and $sensitiveHit)

                if ($RiskyOnly -and -not $risky) { continue }

                [pscustomobject]@{
                    ComputerName  = $computer
                    RecordType    = 'Rule'
                    Name          = $rule.DisplayName
                    Enabled       = $rule.Enabled
                    Direction     = $rule.Direction
                    Action        = $rule.Action
                    Protocol      = $port.Protocol
                    LocalPort     = $localPorts
                    RemoteAddress = $remoteAddress
                    Program       = $app.Program
                    Profile       = $rule.Profile
                    Risky         = [bool]$risky
                    Note          = if ($risky) {
                                        "Inbound allow from any address on $($sensitiveHit -join ', ') ($(($sensitiveHit | ForEach-Object { $sensitivePorts[$_] }) -join ', '))"
                                    } else { $null }
                }
            }

            if ($cimSession) { Remove-CimSession -CimSession $cimSession -ErrorAction SilentlyContinue }
        }
        catch {
            Write-Warning "[$computer] Firewall query failed: $($_.Exception.Message)"
        }
    }
}
