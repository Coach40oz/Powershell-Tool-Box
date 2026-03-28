<#
.SYNOPSIS
    Lists all SMB shares and their permissions on the local machine.
.DESCRIPTION
    Audits network shares for overly permissive access, helping identify security risks.
.EXAMPLE
    .\22-Get-OpenShares.ps1
#>

$shares = Get-SmbShare | Where-Object { $_.Name -notmatch '^\$' -and $_.Name -ne 'IPC$' }

foreach ($share in $shares) {
    $access = Get-SmbShareAccess -Name $share.Name -ErrorAction SilentlyContinue

    Write-Host "`nShare: $($share.Name) ($($share.Path))" -ForegroundColor Cyan

    $access | Select-Object AccountName, AccessControlType, AccessRight | Format-Table -AutoSize
}
