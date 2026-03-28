<#
.SYNOPSIS
    Retrieves the public IP address and geolocation info.
.DESCRIPTION
    Queries an external API to find the machine's public-facing IP and location details.
.EXAMPLE
    .\07-Get-PublicIP.ps1
#>

try {
    $ipInfo = Invoke-RestMethod -Uri "https://ipinfo.io/json" -TimeoutSec 10

    [PSCustomObject]@{
        PublicIP  = $ipInfo.ip
        City      = $ipInfo.city
        Region    = $ipInfo.region
        Country   = $ipInfo.country
        Org       = $ipInfo.org
        Timezone  = $ipInfo.timezone
    }
}
catch {
    Write-Error "Failed to retrieve public IP info: $_"
}
