<#
.SYNOPSIS
    Reports SMB shares with their share permissions, NTFS permissions and open sessions.

.DESCRIPTION
    Share auditing in one place: which shares exist, who can reach them at the share level,
    what the underlying folder ACL says, and who is connected right now. Flags shares that
    grant Everyone full control, which is the classic accidental exposure.

.PARAMETER ComputerName
    Computers to query. Defaults to the local machine.

.PARAMETER IncludeHidden
    Include administrative shares (C$, ADMIN$, IPC$).

.PARAMETER RiskyOnly
    Return only shares that grant Everyone or Authenticated Users broad access.

.EXAMPLE
    .\Get-SmbShareReport.ps1 -RiskyOnly

.EXAMPLE
    .\Get-SmbShareReport.ps1 -ComputerName FILESRV01 | Format-List

.NOTES
    Part of the PowerShell Tool Box. Requires the SmbShare module and elevation.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$IncludeHidden,
    [switch]$RiskyOnly
)

process {
    foreach ($computer in $ComputerName) {
        try {
            $cimSession = $null
            if ($computer -ne $env:COMPUTERNAME -and $computer -ne 'localhost') {
                $cimSession = New-CimSession -ComputerName $computer -ErrorAction Stop
            }
            $common = @{ ErrorAction = 'Stop' }
            if ($cimSession) { $common.CimSession = $cimSession }

            $shares = Get-SmbShare @common
            if (-not $IncludeHidden) {
                $shares = $shares | Where-Object { $_.Name -notlike '*$' }
            }

            $sessions = try { Get-SmbSession @common } catch { @() }

            foreach ($share in $shares) {
                $sharePerms = try {
                    Get-SmbShareAccess -Name $share.Name @common |
                        ForEach-Object { '{0}: {1} ({2})' -f $_.AccountName, $_.AccessRight, $_.AccessControlType }
                } catch { @('Unavailable') }

                $ntfsPerms = if (-not $cimSession -and (Test-Path -LiteralPath $share.Path -ErrorAction SilentlyContinue)) {
                    try {
                        (Get-Acl -LiteralPath $share.Path).Access |
                            ForEach-Object { '{0}: {1}' -f $_.IdentityReference, $_.FileSystemRights }
                    } catch { @('Access denied') }
                } else { @('Not evaluated (remote)') }

                $openSessions = @($sessions | Where-Object { $_.ScopeName -eq $share.ScopeName })

                $risky = ($sharePerms -join ' ') -match '(Everyone|Authenticated Users).*(Full|Change)'

                if ($RiskyOnly -and -not $risky) { continue }

                [pscustomobject]@{
                    ComputerName     = $computer
                    ShareName        = $share.Name
                    Path             = $share.Path
                    Description      = $share.Description
                    ShareType        = $share.ShareType
                    ContinuouslyAvailable = $share.ContinuouslyAvailable
                    EncryptData      = $share.EncryptData
                    SharePermissions = ($sharePerms -join '; ')
                    NtfsPermissions  = ($ntfsPerms  -join '; ')
                    ActiveSessions   = $openSessions.Count
                    ConnectedUsers   = (($openSessions | Select-Object -ExpandProperty ClientUserName -Unique) -join ', ')
                    OverlyPermissive = [bool]$risky
                }
            }

            if ($cimSession) { Remove-CimSession -CimSession $cimSession -ErrorAction SilentlyContinue }
        }
        catch {
            Write-Warning "[$computer] Share query failed: $($_.Exception.Message)"
        }
    }
}
