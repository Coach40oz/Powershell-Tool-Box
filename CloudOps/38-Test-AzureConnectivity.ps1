<#
.SYNOPSIS
    Tests connectivity to common Azure and M365 service endpoints.
.DESCRIPTION
    Verifies that the machine can reach key Azure, Office 365, and Entra ID endpoints.
.EXAMPLE
    .\38-Test-AzureConnectivity.ps1
#>

$endpoints = @(
    @{ Name = "Azure Portal";         Url = "https://portal.azure.com" },
    @{ Name = "Azure AD / Entra ID";  Url = "https://login.microsoftonline.com" },
    @{ Name = "Microsoft Graph";      Url = "https://graph.microsoft.com" },
    @{ Name = "Office 365";           Url = "https://outlook.office365.com" },
    @{ Name = "Azure Management";     Url = "https://management.azure.com" },
    @{ Name = "Azure Storage";        Url = "https://blob.core.windows.net" },
    @{ Name = "Azure Key Vault";      Url = "https://vault.azure.net" }
)

Write-Host "Testing Azure/M365 endpoint connectivity...`n" -ForegroundColor Cyan

foreach ($ep in $endpoints) {
    try {
        $response = Invoke-WebRequest -Uri $ep.Url -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
        $status = "Reachable ($($response.StatusCode))"
        $color = "Green"
    }
    catch [System.Net.WebException] {
        if ($_.Exception.Response) {
            $status = "Reachable (HTTP $([int]$_.Exception.Response.StatusCode))"
            $color = "Yellow"
        }
        else {
            $status = "Unreachable"
            $color = "Red"
        }
    }
    catch {
        $status = "Error: $($_.Exception.Message)"
        $color = "Red"
    }

    Write-Host "  $($ep.Name.PadRight(25)) $status" -ForegroundColor $color
}
