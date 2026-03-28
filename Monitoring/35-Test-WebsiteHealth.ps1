<#
.SYNOPSIS
    Checks the availability and response time of websites.
.DESCRIPTION
    Sends HTTP requests to a list of URLs and reports status codes and response times.
.PARAMETER Urls
    Array of URLs to check.
.EXAMPLE
    .\35-Test-WebsiteHealth.ps1 -Urls "https://google.com","https://github.com","https://intranet.local"
#>

param(
    [Parameter(Mandatory)]
    [string[]]$Urls
)

foreach ($url in $Urls) {
    try {
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
        $stopwatch.Stop()

        [PSCustomObject]@{
            URL          = $url
            StatusCode   = $response.StatusCode
            ResponseTime = "$($stopwatch.ElapsedMilliseconds)ms"
            Status       = "OK"
        }
    }
    catch {
        [PSCustomObject]@{
            URL          = $url
            StatusCode   = "N/A"
            ResponseTime = "N/A"
            Status       = "FAILED: $($_.Exception.Message)"
        }
    }
}
