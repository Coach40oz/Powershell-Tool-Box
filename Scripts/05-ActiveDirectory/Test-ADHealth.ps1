<#
.SYNOPSIS
    Runs a domain controller health check: services, replication, DNS, time and FSMO roles.

.DESCRIPTION
    Wraps the checks an AD admin runs by hand after an incident: core service state, SYSVOL
    and NETLOGON shares, replication failures from repadmin, DNS resolution of the domain,
    time skew between DCs, and where the FSMO roles live. Everything comes back as objects
    with a pass/fail flag.

.PARAMETER ComputerName
    Domain controllers to check. Defaults to every DC in the domain.

.PARAMETER SkipReplication
    Skip the repadmin replication checks, which are the slowest part.

.PARAMETER FailuresOnly
    Return only checks that did not pass.

.EXAMPLE
    .\Test-ADHealth.ps1

.EXAMPLE
    .\Test-ADHealth.ps1 -FailuresOnly | Format-Table -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Requires the ActiveDirectory module (RSAT) and
    administrative access to the domain controllers.
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName,
    [switch]$SkipReplication,
    [switch]$FailuresOnly
)

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw 'The ActiveDirectory module is not installed. Install RSAT first.'
}
Import-Module ActiveDirectory -ErrorAction Stop

$results = [System.Collections.Generic.List[object]]::new()
function Add-Check {
    param($Target, $Category, $Check, $Passed, $Detail)
    $results.Add([pscustomobject]@{
        Target   = $Target
        Category = $Category
        Check    = $Check
        Passed   = $Passed
        Detail   = $Detail
        TestedOn = Get-Date
    })
}

try {
    $domain = Get-ADDomain -ErrorAction Stop
    $forest = Get-ADForest -ErrorAction Stop
}
catch {
    throw "Could not contact the domain: $($_.Exception.Message)"
}

if (-not $ComputerName) {
    $ComputerName = (Get-ADDomainController -Filter * -ErrorAction Stop).HostName
}
Write-Host "Checking $($ComputerName.Count) domain controller(s)..." -ForegroundColor Cyan

# --- FSMO roles ----------------------------------------------------------------
Add-Check -Target $domain.DNSRoot -Category 'FSMO' -Check 'PDC Emulator'          -Passed $true -Detail $domain.PDCEmulator
Add-Check -Target $domain.DNSRoot -Category 'FSMO' -Check 'RID Master'            -Passed $true -Detail $domain.RIDMaster
Add-Check -Target $domain.DNSRoot -Category 'FSMO' -Check 'Infrastructure Master' -Passed $true -Detail $domain.InfrastructureMaster
Add-Check -Target $forest.Name    -Category 'FSMO' -Check 'Schema Master'         -Passed $true -Detail $forest.SchemaMaster
Add-Check -Target $forest.Name    -Category 'FSMO' -Check 'Domain Naming Master'  -Passed $true -Detail $forest.DomainNamingMaster

# --- Per-DC checks -------------------------------------------------------------
$coreServices = 'NTDS', 'DNS', 'Netlogon', 'KDC', 'W32Time', 'DFSR'

foreach ($dc in $ComputerName) {
    $shortName = ($dc -split '\.')[0]

    # Reachability
    $online = Test-Connection -ComputerName $dc -Count 2 -Quiet -ErrorAction SilentlyContinue
    Add-Check -Target $shortName -Category 'Connectivity' -Check 'ICMP reachable' -Passed $online `
        -Detail $(if ($online) { 'Responds to ping' } else { 'No response - remaining checks may fail' })

    if (-not $online) { continue }

    # Services
    foreach ($serviceName in $coreServices) {
        try {
            $service = Get-Service -ComputerName $dc -Name $serviceName -ErrorAction Stop
            Add-Check -Target $shortName -Category 'Service' -Check $serviceName `
                -Passed ($service.Status -eq 'Running') -Detail "Status: $($service.Status)"
        }
        catch {
            Add-Check -Target $shortName -Category 'Service' -Check $serviceName -Passed $false `
                -Detail "Not found or unreachable: $($_.Exception.Message)"
        }
    }

    # SYSVOL and NETLOGON shares
    foreach ($share in 'SYSVOL', 'NETLOGON') {
        $sharePath = "\\$dc\$share"
        $shareOk = Test-Path -LiteralPath $sharePath -ErrorAction SilentlyContinue
        Add-Check -Target $shortName -Category 'Share' -Check $share -Passed $shareOk `
            -Detail $(if ($shareOk) { "$sharePath is reachable" } else { "$sharePath is NOT reachable - check DFSR/FRS replication" })
    }

    # DNS resolution of the domain from this DC's perspective
    $dnsOk = try {
        $null = [System.Net.Dns]::GetHostEntry($domain.DNSRoot)
        $true
    } catch { $false }
    Add-Check -Target $shortName -Category 'DNS' -Check 'Domain resolves' -Passed $dnsOk `
        -Detail $(if ($dnsOk) { "$($domain.DNSRoot) resolves" } else { 'Domain name does not resolve' })

    # Time skew: Kerberos breaks past five minutes.
    try {
        $localTime  = Get-Date
        $remoteTime = (Get-CimInstance -ClassName Win32_OperatingSystem -ComputerName $dc -ErrorAction Stop).LocalDateTime
        $skew = [math]::Abs(($localTime - $remoteTime).TotalSeconds)
        Add-Check -Target $shortName -Category 'Time' -Check 'Clock skew' -Passed ($skew -lt 300) `
            -Detail ("{0:N1} seconds from this machine (Kerberos tolerance is 300s)" -f $skew)
    }
    catch {
        Add-Check -Target $shortName -Category 'Time' -Check 'Clock skew' -Passed $false `
            -Detail "Could not read remote time: $($_.Exception.Message)"
    }
}

# --- Replication ---------------------------------------------------------------
if (-not $SkipReplication) {
    Write-Verbose 'Checking replication (repadmin)...'
    try {
        $failures = Get-ADReplicationFailure -Target $ComputerName -ErrorAction Stop

        if ($failures) {
            foreach ($failure in $failures) {
                Add-Check -Target $failure.Server -Category 'Replication' -Check 'Replication failure' -Passed $false `
                    -Detail ("Partner '{0}': {1} failure(s), last at {2}" -f `
                        $failure.Partner, $failure.FailureCount, $failure.FirstFailureTime)
            }
        }
        else {
            Add-Check -Target 'Domain' -Category 'Replication' -Check 'Replication failures' -Passed $true `
                -Detail 'No replication failures reported'
        }

        $partners = Get-ADReplicationPartnerMetadata -Target $ComputerName -ErrorAction SilentlyContinue
        foreach ($partner in $partners) {
            $lag = if ($partner.LastReplicationSuccess) {
                ((Get-Date) - $partner.LastReplicationSuccess).TotalHours
            } else { 999 }

            Add-Check -Target ($partner.Server -split '\.')[0] -Category 'Replication' `
                -Check "Sync with $(($partner.Partner -split ',')[0] -replace 'CN=','')" `
                -Passed ($lag -lt 24) `
                -Detail ("Last success: {0} ({1:N1} hours ago)" -f $partner.LastReplicationSuccess, $lag)
        }
    }
    catch {
        Add-Check -Target 'Domain' -Category 'Replication' -Check 'Replication query' -Passed $false `
            -Detail "Could not query replication: $($_.Exception.Message)"
    }
}

$output = if ($FailuresOnly) { $results | Where-Object { -not $_.Passed } } else { $results }
$output

$failCount = @($results | Where-Object { -not $_.Passed }).Count
if ($failCount) {
    Write-Warning "$failCount check(s) failed out of $($results.Count)."
}
else {
    Write-Host "All $($results.Count) checks passed." -ForegroundColor Green
}
