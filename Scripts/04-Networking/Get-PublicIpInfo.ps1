<#
.SYNOPSIS
    Retrieves the public IP address and geolocation details of the current connection.

.DESCRIPTION
    Queries a public IP lookup service and returns the external address, ISP, and location.
    Useful for confirming which egress a machine is using, verifying that a VPN tunnel is
    actually carrying traffic, or documenting a site's outbound address.

.PARAMETER Service
    Lookup provider: ipinfo, ipapi or ifconfig. Default ipinfo.

.PARAMETER TimeoutSeconds
    HTTP timeout. Default 10.

.EXAMPLE
    .\Get-PublicIpInfo.ps1

.EXAMPLE
    .\Get-PublicIpInfo.ps1 -Service ipapi | Format-List

.NOTES
    Part of the PowerShell Tool Box. Requires outbound HTTPS. These are free public
    endpoints with rate limits; do not call them in a tight loop.
#>
[CmdletBinding()]
param(
    [ValidateSet('ipinfo', 'ipapi', 'ifconfig')][string]$Service = 'ipinfo',
    [ValidateRange(1, 120)][int]$TimeoutSeconds = 10
)

$endpoints = @{
    ipinfo   = 'https://ipinfo.io/json'
    ipapi    = 'http://ip-api.com/json'
    ifconfig = 'https://ifconfig.co/json'
}

# Ensure TLS 1.2 on older Windows PowerShell hosts.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

try {
    $response = Invoke-RestMethod -Uri $endpoints[$Service] -TimeoutSec $TimeoutSeconds -ErrorAction Stop
}
catch {
    throw "Lookup failed against '$Service': $($_.Exception.Message)"
}

# Each provider names its fields differently; normalise them.
$result = switch ($Service) {
    'ipinfo' {
        [pscustomobject]@{
            PublicIP  = $response.ip
            Hostname  = $response.hostname
            City      = $response.city
            Region    = $response.region
            Country   = $response.country
            PostalCode= $response.postal
            Location  = $response.loc
            ISP       = $response.org
            TimeZone  = $response.timezone
        }
    }
    'ipapi' {
        [pscustomobject]@{
            PublicIP  = $response.query
            Hostname  = $response.reverse
            City      = $response.city
            Region    = $response.regionName
            Country   = $response.country
            PostalCode= $response.zip
            Location  = "$($response.lat),$($response.lon)"
            ISP       = $response.isp
            TimeZone  = $response.timezone
        }
    }
    'ifconfig' {
        [pscustomobject]@{
            PublicIP  = $response.ip
            Hostname  = $response.hostname
            City      = $response.city
            Region    = $response.region_name
            Country   = $response.country
            PostalCode= $response.zip_code
            Location  = "$($response.latitude),$($response.longitude)"
            ISP       = $response.asn_org
            TimeZone  = $response.time_zone
        }
    }
}

$localIPs = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' }).IPAddress

$result | Add-Member -NotePropertyName LocalIP       -NotePropertyValue ($localIPs -join ', ') -PassThru |
          Add-Member -NotePropertyName Provider      -NotePropertyValue $Service -PassThru |
          Add-Member -NotePropertyName QueriedOn     -NotePropertyValue (Get-Date) -PassThru
