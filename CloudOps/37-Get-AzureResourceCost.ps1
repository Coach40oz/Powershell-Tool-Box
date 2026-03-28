<#
.SYNOPSIS
    Retrieves Azure cost data for the current billing period.
.DESCRIPTION
    Uses Azure Cost Management to pull resource costs grouped by resource group or service.
.PARAMETER DaysBack
    Number of days to look back. Default 30.
.EXAMPLE
    .\37-Get-AzureResourceCost.ps1
    .\37-Get-AzureResourceCost.ps1 -DaysBack 7
#>

param(
    [int]$DaysBack = 30
)

if (-not (Get-Module -ListAvailable -Name Az.CostManagement)) {
    Write-Error "Az.CostManagement module not installed. Run: Install-Module Az.CostManagement -Scope CurrentUser"
    return
}

$startDate = (Get-Date).AddDays(-$DaysBack).ToString("yyyy-MM-dd")
$endDate = (Get-Date).ToString("yyyy-MM-dd")

$context = Get-AzContext
if (-not $context) {
    Write-Error "Not logged into Azure. Run: Connect-AzAccount"
    return
}

Write-Host "Fetching costs from $startDate to $endDate..." -ForegroundColor Cyan

$usage = Get-AzConsumptionUsageDetail -StartDate $startDate -EndDate $endDate -ErrorAction Stop

$summary = $usage | Group-Object -Property ConsumedService | ForEach-Object {
    [PSCustomObject]@{
        Service   = $_.Name
        Cost      = [math]::Round(($_.Group | Measure-Object PretaxCost -Sum).Sum, 2)
        Currency  = $_.Group[0].Currency
        Resources = $_.Count
    }
} | Sort-Object Cost -Descending

$totalCost = ($summary | Measure-Object Cost -Sum).Sum
Write-Host "`nTotal Cost: $([math]::Round($totalCost, 2)) $($summary[0].Currency)" -ForegroundColor Yellow

$summary | Format-Table -AutoSize
