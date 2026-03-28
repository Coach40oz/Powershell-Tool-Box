<#
.SYNOPSIS
    Fetches current weather for a given location using a free API.
.DESCRIPTION
    Quick utility to check weather from the terminal using wttr.in (no API key needed).
.PARAMETER Location
    City name or location. Default uses IP-based geolocation.
.PARAMETER Format
    Output format: "short" for one-line, "full" for detailed. Default "short".
.EXAMPLE
    .\50-Get-WeatherReport.ps1
    .\50-Get-WeatherReport.ps1 -Location "New York" -Format full
#>

param(
    [string]$Location = "",
    [ValidateSet('short','full')]
    [string]$Format = "short"
)

$encodedLocation = [System.Uri]::EscapeDataString($Location)

try {
    if ($Format -eq "short") {
        $url = "https://wttr.in/${encodedLocation}?format=%l:+%C+%t+%h+%w"
        $weather = Invoke-RestMethod -Uri $url -TimeoutSec 10
        Write-Host $weather
    }
    else {
        $url = "https://wttr.in/${encodedLocation}?format=3"
        $summary = Invoke-RestMethod -Uri $url -TimeoutSec 10
        Write-Host $summary

        $url = "https://wttr.in/${encodedLocation}?0QT"
        $detail = Invoke-RestMethod -Uri $url -TimeoutSec 10
        Write-Host $detail
    }
}
catch {
    Write-Error "Failed to fetch weather data: $_"
}
