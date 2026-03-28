<#
.SYNOPSIS
    Lists all Azure VMs and their power state.
.DESCRIPTION
    Queries Azure Resource Manager for VM status across all subscriptions or a specific one.
.PARAMETER SubscriptionId
    Optional Azure subscription ID to scope the query.
.EXAMPLE
    .\36-Get-AzureVMStatus.ps1
    .\36-Get-AzureVMStatus.ps1 -SubscriptionId "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
#>

param(
    [string]$SubscriptionId
)

if (-not (Get-Module -ListAvailable -Name Az.Compute)) {
    Write-Error "Az module not installed. Run: Install-Module Az -Scope CurrentUser"
    return
}

if ($SubscriptionId) {
    Set-AzContext -SubscriptionId $SubscriptionId | Out-Null
}

Get-AzVM -Status | Select-Object `
    Name,
    ResourceGroupName,
    Location,
    @{N='Size'; E={$_.HardwareProfile.VmSize}},
    @{N='OS'; E={$_.StorageProfile.OsDisk.OsType}},
    @{N='PowerState'; E={$_.PowerState}},
    @{N='ProvisionState'; E={$_.ProvisioningState}} |
    Sort-Object ResourceGroupName, Name |
    Format-Table -AutoSize
