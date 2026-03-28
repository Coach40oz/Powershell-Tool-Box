<#
.SYNOPSIS
    Reports on Microsoft 365 license usage via Microsoft Graph.
.DESCRIPTION
    Connects to Microsoft Graph and lists license SKUs with total, assigned, and available counts.
.EXAMPLE
    .\40-Get-M365LicenseReport.ps1
#>

if (-not (Get-Module -ListAvailable -Name Microsoft.Graph.Users)) {
    Write-Error "Microsoft.Graph module not installed. Run: Install-Module Microsoft.Graph -Scope CurrentUser"
    return
}

# Connect to Graph (will prompt for auth if not already connected)
try {
    $context = Get-MgContext
    if (-not $context) {
        Connect-MgGraph -Scopes "Organization.Read.All" -ErrorAction Stop
    }
}
catch {
    Write-Error "Failed to connect to Microsoft Graph: $_"
    return
}

$licenses = Get-MgSubscribedSku -ErrorAction Stop

$licenses | ForEach-Object {
    [PSCustomObject]@{
        License    = $_.SkuPartNumber
        Total      = $_.PrepaidUnits.Enabled
        Assigned   = $_.ConsumedUnits
        Available  = $_.PrepaidUnits.Enabled - $_.ConsumedUnits
        UsagePercent = if ($_.PrepaidUnits.Enabled -gt 0) {
            [math]::Round(($_.ConsumedUnits / $_.PrepaidUnits.Enabled) * 100, 1)
        } else { 0 }
    }
} | Sort-Object UsagePercent -Descending | Format-Table -AutoSize
