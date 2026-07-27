<#
.SYNOPSIS
    Queries DNS records for one or more domains and compares answers across resolvers.

.DESCRIPTION
    Pulls the record types that matter for mail and web hosting (A, MX, TXT, SPF, DMARC,
    NS, SOA) and can query several resolvers side by side, which makes DNS propagation and
    split-horizon problems obvious.

.PARAMETER Domain
    Domain names to query.

.PARAMETER Type
    Record types to retrieve. Default A, AAAA, MX, NS, TXT, SOA.

.PARAMETER Server
    DNS servers to query. Defaults to the system resolver. Supply several to compare.

.PARAMETER IncludeMailRecords
    Also look up the _dmarc and default._domainkey subdomains.

.EXAMPLE
    .\Get-DnsRecordReport.ps1 -Domain contoso.com -IncludeMailRecords

.EXAMPLE
    .\Get-DnsRecordReport.ps1 -Domain contoso.com -Server 8.8.8.8,1.1.1.1 -Type A |
        Group-Object Server

.NOTES
    Part of the PowerShell Tool Box. Requires the DnsClient module (Windows 8/2012+).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, ValueFromPipeline)][string[]]$Domain,
    [ValidateSet('A', 'AAAA', 'MX', 'NS', 'TXT', 'SOA', 'CNAME', 'SRV', 'PTR')]
    [string[]]$Type = @('A', 'AAAA', 'MX', 'NS', 'TXT', 'SOA'),
    [string[]]$Server,
    [switch]$IncludeMailRecords
)

process {
    foreach ($d in $Domain) {

        $names = [System.Collections.Generic.List[object]]::new()
        foreach ($t in $Type) { $names.Add([pscustomobject]@{ Name = $d; Type = $t }) }

        if ($IncludeMailRecords) {
            $names.Add([pscustomobject]@{ Name = "_dmarc.$d";              Type = 'TXT' })
            $names.Add([pscustomobject]@{ Name = "default._domainkey.$d";  Type = 'TXT' })
            $names.Add([pscustomobject]@{ Name = "_autodiscover._tcp.$d";  Type = 'SRV' })
        }

        $servers = if ($Server) { $Server } else { @($null) }

        foreach ($srv in $servers) {
            foreach ($query in $names) {
                $resolveArgs = @{
                    Name        = $query.Name
                    Type        = $query.Type
                    ErrorAction = 'Stop'
                }
                if ($srv) { $resolveArgs.Server = $srv }

                try {
                    $records = Resolve-DnsName @resolveArgs | Where-Object { $_.QueryType -eq $query.Type }

                    foreach ($r in $records) {
                        $value = switch ($query.Type) {
                            'A'     { $r.IPAddress }
                            'AAAA'  { $r.IPAddress }
                            'MX'    { "{0} (priority {1})" -f $r.NameExchange, $r.Preference }
                            'NS'    { $r.NameHost }
                            'CNAME' { $r.NameHost }
                            'TXT'   { ($r.Strings -join ' ') }
                            'SOA'   { "{0} serial {1}" -f $r.PrimaryServer, $r.SerialNumber }
                            'SRV'   { "{0}:{1} (priority {2})" -f $r.NameTarget, $r.Port, $r.Priority }
                            default { $r.ToString() }
                        }

                        [pscustomobject]@{
                            Domain     = $d
                            QueryName  = $query.Name
                            Type       = $query.Type
                            Value      = $value
                            TTL        = $r.TTL
                            Server     = if ($srv) { $srv } else { 'System resolver' }
                            Note       = if ($query.Type -eq 'TXT' -and $value -like 'v=spf1*')   { 'SPF record' }
                                         elseif ($query.Type -eq 'TXT' -and $value -like 'v=DMARC1*') { 'DMARC record' }
                                         else { $null }
                        }
                    }
                }
                catch {
                    [pscustomobject]@{
                        Domain    = $d
                        QueryName = $query.Name
                        Type      = $query.Type
                        Value     = $null
                        TTL       = $null
                        Server    = if ($srv) { $srv } else { 'System resolver' }
                        Note      = "No record / lookup failed: $($_.Exception.Message)"
                    }
                }
            }
        }
    }
}
