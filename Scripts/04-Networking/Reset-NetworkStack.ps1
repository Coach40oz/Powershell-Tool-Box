<#
.SYNOPSIS
    Resets the Windows TCP/IP stack, Winsock, DNS cache and DHCP lease.

.DESCRIPTION
    The escalating sequence of network repair steps, wrapped in one script with a report of
    what each step returned. Levels let you start gentle: Soft flushes caches and renews
    DHCP, Full also resets Winsock and the IP stack (which needs a reboot).

.PARAMETER Level
    Soft (cache flush and DHCP renew), Standard (adds adapter restart) or Full (adds Winsock
    and TCP/IP stack reset, requiring a reboot). Default Soft.

.PARAMETER InterfaceAlias
    Restrict adapter operations to this interface. Defaults to all connected adapters.

.PARAMETER Restart
    Reboot automatically after a Full reset.

.EXAMPLE
    .\Reset-NetworkStack.ps1 -Level Soft

.EXAMPLE
    .\Reset-NetworkStack.ps1 -Level Full -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. A Full reset drops all
    connections; do not run it over an RDP session to the target machine.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [ValidateSet('Soft', 'Standard', 'Full')][string]$Level = 'Soft',
    [string]$InterfaceAlias,
    [switch]$Restart
)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    throw 'This script must be run from an elevated PowerShell session.'
}

function Invoke-Step {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$Name, [scriptblock]$Action)
    if (-not $PSCmdlet.ShouldProcess($Name, 'Execute network reset step')) {
        return [pscustomobject]@{ Step = $Name; Success = $null; Output = 'Skipped (WhatIf)' }
    }
    try {
        $output = & $Action 2>&1 | Out-String
        [pscustomobject]@{
            Step    = $Name
            Success = $true
            Output  = $output.Trim()
        }
    }
    catch {
        [pscustomobject]@{
            Step    = $Name
            Success = $false
            Output  = $_.Exception.Message
        }
    }
}

$results = [System.Collections.Generic.List[object]]::new()

# --- Soft: caches and leases ---------------------------------------------------
$results.Add((Invoke-Step -Name 'Flush DNS cache'      -Action { ipconfig /flushdns }))
$results.Add((Invoke-Step -Name 'Release DHCP lease'   -Action { ipconfig /release }))
$results.Add((Invoke-Step -Name 'Renew DHCP lease'     -Action { ipconfig /renew }))
$results.Add((Invoke-Step -Name 'Re-register DNS'      -Action { ipconfig /registerdns }))
$results.Add((Invoke-Step -Name 'Clear ARP cache'      -Action { netsh interface ip delete arpcache }))
$results.Add((Invoke-Step -Name 'Clear NetBIOS cache'  -Action { nbtstat -R }))

# --- Standard: bounce the adapters --------------------------------------------
if ($Level -in 'Standard', 'Full') {
    $adapterFilter = { $_.Status -eq 'Up' }
    if ($InterfaceAlias) {
        $adapterFilter = { $_.Name -eq $InterfaceAlias }
    }

    foreach ($adapter in (Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object $adapterFilter)) {
        $name = $adapter.Name
        $results.Add((Invoke-Step -Name "Restart adapter '$name'" -Action {
            Restart-NetAdapter -Name $name -Confirm:$false -ErrorAction Stop
            "Adapter '$name' restarted"
        }))
    }
}

# --- Full: stack level ---------------------------------------------------------
$rebootRequired = $false
if ($Level -eq 'Full') {
    $results.Add((Invoke-Step -Name 'Reset Winsock catalog' -Action { netsh winsock reset }))
    $results.Add((Invoke-Step -Name 'Reset TCP/IP stack'    -Action { netsh int ip reset }))
    $results.Add((Invoke-Step -Name 'Reset IPv6'            -Action { netsh int ipv6 reset }))
    $results.Add((Invoke-Step -Name 'Reset proxy settings'  -Action { netsh winhttp reset proxy }))
    $rebootRequired = $true
}

$results

if ($rebootRequired) {
    Write-Warning 'A reboot is required to finish the Winsock and TCP/IP stack reset.'
    if ($Restart -and $PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Restart computer')) {
        Restart-Computer -Force
    }
}

$failed = $results | Where-Object { $_.Success -eq $false }
if ($failed) {
    Write-Warning "$($failed.Count) step(s) failed. Review the Output column."
}
else {
    Write-Host "Network reset ($Level) completed." -ForegroundColor Green
}
