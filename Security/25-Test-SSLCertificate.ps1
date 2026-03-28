<#
.SYNOPSIS
    Checks SSL/TLS certificate expiration for one or more websites.
.DESCRIPTION
    Connects to HTTPS endpoints and reports certificate details and days until expiration.
.PARAMETER Urls
    Array of URLs or hostnames to check.
.PARAMETER WarningDays
    Days before expiry to flag as warning. Default 30.
.EXAMPLE
    .\25-Test-SSLCertificate.ps1 -Urls "google.com","github.com","expired.badssl.com"
#>

param(
    [Parameter(Mandatory)]
    [string[]]$Urls,

    [int]$WarningDays = 30
)

foreach ($url in $Urls) {
    $hostname = $url -replace '^https?://', '' -replace '/.*$', ''

    try {
        $request = [System.Net.HttpWebRequest]::Create("https://$hostname")
        $request.Timeout = 10000
        $request.AllowAutoRedirect = $false

        try { $request.GetResponse() | Out-Null } catch {}

        $cert = $request.ServicePoint.Certificate
        if (-not $cert) { throw "No certificate returned" }

        $expiry = [datetime]::Parse($cert.GetExpirationDateString())
        $daysLeft = [math]::Round(($expiry - (Get-Date)).TotalDays, 0)
        $status = if ($daysLeft -lt 0) { "EXPIRED" }
                  elseif ($daysLeft -le $WarningDays) { "WARNING" }
                  else { "OK" }

        [PSCustomObject]@{
            Host      = $hostname
            Subject   = $cert.Subject
            Issuer    = $cert.Issuer.Split(',')[0]
            Expires   = $expiry.ToString("yyyy-MM-dd")
            DaysLeft  = $daysLeft
            Status    = $status
        }
    }
    catch {
        [PSCustomObject]@{
            Host      = $hostname
            Subject   = "N/A"
            Issuer    = "N/A"
            Expires   = "N/A"
            DaysLeft  = "N/A"
            Status    = "ERROR: $_"
        }
    }
}
