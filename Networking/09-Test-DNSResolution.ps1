<#
.SYNOPSIS
    Tests DNS resolution for a list of hostnames.
.DESCRIPTION
    Resolves each hostname and reports success/failure with the resolved IP addresses.
.PARAMETER Hostnames
    Array of hostnames to resolve.
.EXAMPLE
    .\09-Test-DNSResolution.ps1 -Hostnames "google.com","github.com","intranet.local"
#>

param(
    [Parameter(Mandatory)]
    [string[]]$Hostnames
)

foreach ($hostname in $Hostnames) {
    try {
        $result = Resolve-DnsName -Name $hostname -ErrorAction Stop
        $ips = ($result | Where-Object { $_.QueryType -in 'A','AAAA' }).IPAddress -join ', '

        [PSCustomObject]@{
            Hostname = $hostname
            Resolved = $true
            IPs      = $ips
        }
    }
    catch {
        [PSCustomObject]@{
            Hostname = $hostname
            Resolved = $false
            IPs      = "N/A"
        }
    }
}
