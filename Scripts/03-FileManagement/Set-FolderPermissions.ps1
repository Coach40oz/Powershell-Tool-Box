<#
.SYNOPSIS
    Grants, revokes or resets NTFS permissions on a folder.

.DESCRIPTION
    Wraps the .NET ACL API so common permission jobs are one line instead of twenty. Can
    add or remove an access rule, strip inheritance while preserving existing entries, or
    reset a tree so every child re-inherits from the parent.

.PARAMETER Path
    Folder to modify.

.PARAMETER Identity
    User or group, e.g. 'CORP\Helpdesk' or 'BUILTIN\Users'.

.PARAMETER Permission
    Rights to apply: Read, Write, Modify, FullControl or ReadAndExecute.

.PARAMETER Action
    Grant, Deny, Revoke or Reset. Default Grant.

.PARAMETER NoInherit
    Convert inherited entries to explicit ones and disable further inheritance.

.PARAMETER Recurse
    Apply the change to subfolders and files as well (via inheritance flags).

.EXAMPLE
    .\Set-FolderPermissions.ps1 -Path D:\Shares\Finance -Identity 'CORP\Finance' -Permission Modify

.EXAMPLE
    .\Set-FolderPermissions.ps1 -Path D:\Shares\Temp -Action Reset

.NOTES
    Part of the PowerShell Tool Box. Requires ownership or the Restore privilege on the target.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Identity,
    [ValidateSet('Read', 'Write', 'Modify', 'FullControl', 'ReadAndExecute')]
    [string]$Permission = 'Read',
    [ValidateSet('Grant', 'Deny', 'Revoke', 'Reset')][string]$Action = 'Grant',
    [switch]$NoInherit,
    [switch]$Recurse
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}
if ($Action -in 'Grant', 'Deny', 'Revoke' -and -not $Identity) {
    throw "-Identity is required for the '$Action' action."
}

$acl = Get-Acl -LiteralPath $Path

switch ($Action) {
    'Reset' {
        if ($PSCmdlet.ShouldProcess($Path, 'Reset ACL to inherit from parent')) {
            $acl.SetAccessRuleProtection($false, $false)
            # Drop explicit entries so only inherited ones remain.
            $acl.Access | Where-Object { -not $_.IsInherited } | ForEach-Object {
                [void]$acl.RemoveAccessRule($_)
            }
            Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
            Write-Host "ACL reset to inherit on: $Path" -ForegroundColor Green
        }
    }

    default {
        $inheritance = if ($Recurse) { 'ContainerInherit, ObjectInherit' } else { 'None' }
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $Identity,
            [System.Security.AccessControl.FileSystemRights]$Permission,
            [System.Security.AccessControl.InheritanceFlags]$inheritance,
            [System.Security.AccessControl.PropagationFlags]::None,
            $(if ($Action -eq 'Deny') { 'Deny' } else { 'Allow' })
        )

        if ($NoInherit) {
            Write-Verbose 'Converting inherited entries to explicit and disabling inheritance.'
            $acl.SetAccessRuleProtection($true, $true)
        }

        $description = "$Action $Permission for $Identity"
        if ($PSCmdlet.ShouldProcess($Path, $description)) {
            try {
                switch ($Action) {
                    'Revoke' { $acl.RemoveAccessRuleAll($rule) }
                    default  { $acl.AddAccessRule($rule) }
                }
                Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
                Write-Host "Applied: $description on $Path" -ForegroundColor Green
            }
            catch {
                throw "Failed to apply permissions: $($_.Exception.Message)"
            }
        }
    }
}

# Report the resulting ACL.
Get-Acl -LiteralPath $Path | Select-Object -ExpandProperty Access | ForEach-Object {
    [pscustomobject]@{
        Path              = $Path
        Identity          = $_.IdentityReference
        Rights            = $_.FileSystemRights
        AccessType        = $_.AccessControlType
        Inherited         = $_.IsInherited
        InheritanceFlags  = $_.InheritanceFlags
    }
}
