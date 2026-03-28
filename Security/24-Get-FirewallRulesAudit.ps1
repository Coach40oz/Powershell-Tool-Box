<#
.SYNOPSIS
    Exports enabled firewall rules for audit and review.
.DESCRIPTION
    Lists all active Windows Firewall rules with direction, action, ports, and programs.
.PARAMETER Direction
    Filter by direction: Inbound, Outbound, or Both. Default Both.
.EXAMPLE
    .\24-Get-FirewallRulesAudit.ps1
    .\24-Get-FirewallRulesAudit.ps1 -Direction Inbound
#>

param(
    [ValidateSet('Inbound','Outbound','Both')]
    [string]$Direction = 'Both'
)

$rules = Get-NetFirewallRule -Enabled True -ErrorAction SilentlyContinue

if ($Direction -ne 'Both') {
    $rules = $rules | Where-Object { $_.Direction -eq $Direction }
}

$rules | ForEach-Object {
    $portFilter = $_ | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
    $appFilter  = $_ | Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue

    [PSCustomObject]@{
        Name       = $_.DisplayName
        Direction  = $_.Direction
        Action     = $_.Action
        Protocol   = $portFilter.Protocol
        LocalPort  = $portFilter.LocalPort -join ','
        RemotePort = $portFilter.RemotePort -join ','
        Program    = $appFilter.Program
    }
} | Sort-Object Direction, Name | Format-Table -AutoSize
