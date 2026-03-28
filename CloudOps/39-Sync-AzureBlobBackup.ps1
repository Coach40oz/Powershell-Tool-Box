<#
.SYNOPSIS
    Uploads local files to an Azure Blob Storage container.
.DESCRIPTION
    Syncs a local directory to Azure Blob Storage for backup purposes using the Az module.
.PARAMETER LocalPath
    Local directory to upload.
.PARAMETER StorageAccountName
    Azure Storage account name.
.PARAMETER ContainerName
    Blob container name.
.PARAMETER ResourceGroupName
    Resource group containing the storage account.
.EXAMPLE
    .\39-Sync-AzureBlobBackup.ps1 -LocalPath "C:\Backups" -StorageAccountName "mystore" -ContainerName "backups" -ResourceGroupName "rg-prod"
#>

param(
    [Parameter(Mandatory)]
    [string]$LocalPath,

    [Parameter(Mandatory)]
    [string]$StorageAccountName,

    [Parameter(Mandatory)]
    [string]$ContainerName,

    [Parameter(Mandatory)]
    [string]$ResourceGroupName
)

if (-not (Test-Path $LocalPath)) {
    Write-Error "Local path not found: $LocalPath"
    return
}

$storageAccount = Get-AzStorageAccount -ResourceGroupName $ResourceGroupName -Name $StorageAccountName -ErrorAction Stop
$context = $storageAccount.Context

$files = Get-ChildItem -Path $LocalPath -Recurse -File
$uploaded = 0

foreach ($file in $files) {
    $blobName = $file.FullName.Substring($LocalPath.Length).TrimStart('\', '/') -replace '\\', '/'

    try {
        Set-AzStorageBlobContent -File $file.FullName -Container $ContainerName `
            -Blob $blobName -Context $context -Force -ErrorAction Stop | Out-Null
        $uploaded++
        Write-Host "  Uploaded: $blobName" -ForegroundColor Green
    }
    catch {
        Write-Warning "  Failed: $blobName - $_"
    }
}

Write-Host "`nBackup complete. $uploaded/$($files.Count) files uploaded." -ForegroundColor Cyan
