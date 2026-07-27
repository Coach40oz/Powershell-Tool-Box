<#
.SYNOPSIS
    Creates a local user account with a strong generated password and group membership.

.DESCRIPTION
    Creates the account, sets the password policy flags you actually want, and adds it to
    the requested groups. Refuses to create an account that already exists rather than
    silently doing nothing, and returns the generated password once so you can hand it over.

.PARAMETER Name
    Account name to create.

.PARAMETER FullName
    Display name for the account.

.PARAMETER Description
    Account description. Worth filling in: future you will want to know what it is for.

.PARAMETER Password
    Password to set. If omitted, a strong one is generated and returned.

.PARAMETER Group
    Local groups to add the account to. Default 'Users'.

.PARAMETER PasswordNeverExpires
    Set the password to never expire. Only appropriate for service accounts.

.PARAMETER NoPasswordChangeAtLogon
    Do not require a password change at first sign-in.

.PARAMETER AccountExpires
    Date the account should automatically expire. Useful for contractors.

.PARAMETER ComputerName
    Computers to create the account on. Defaults to the local machine.

.EXAMPLE
    .\New-LocalUserAccount.ps1 -Name svc_backup -Description 'Backup service account' -PasswordNeverExpires

.EXAMPLE
    .\New-LocalUserAccount.ps1 -Name contractor1 -FullName 'A Contractor' -AccountExpires (Get-Date).AddMonths(3)

.NOTES
    Part of the PowerShell Tool Box. Requires elevation. The generated password is returned
    in the output object; deliver it out of band and do not leave it in a transcript.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory, Position = 0)][string]$Name,
    [string]$FullName,
    [string]$Description,
    [securestring]$Password,
    [string[]]$Group = @('Users'),
    [switch]$PasswordNeverExpires,
    [switch]$NoPasswordChangeAtLogon,
    [datetime]$AccountExpires,
    [string[]]$ComputerName = $env:COMPUTERNAME
)

function New-StrongPassword {
    param([int]$Length = 20)
    $upper   = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $lower   = 'abcdefghijkmnopqrstuvwxyz'
    $digits  = '23456789'
    $symbols = '!@#$%^&*-_=+'
    $all     = $upper + $lower + $digits + $symbols

    $chars = @(
        $upper[(Get-Random -Maximum $upper.Length)]
        $lower[(Get-Random -Maximum $lower.Length)]
        $digits[(Get-Random -Maximum $digits.Length)]
        $symbols[(Get-Random -Maximum $symbols.Length)]
    )
    $chars += 1..($Length - 4) | ForEach-Object { $all[(Get-Random -Maximum $all.Length)] }
    -join ($chars | Sort-Object { Get-Random })
}

foreach ($computer in $ComputerName) {
    $isLocal = ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost')

    # --- Does it already exist? ---
    $exists = try {
        if ($isLocal) { [bool](Get-LocalUser -Name $Name -ErrorAction SilentlyContinue) }
        else {
            Invoke-Command -ComputerName $computer -ScriptBlock {
                [bool](Get-LocalUser -Name $using:Name -ErrorAction SilentlyContinue)
            } -ErrorAction Stop
        }
    }
    catch {
        Write-Warning "[$computer] Could not check for the account: $($_.Exception.Message)"
        continue
    }

    if ($exists) {
        Write-Warning "[$computer] Account '$Name' already exists; skipping."
        [pscustomobject]@{
            ComputerName = $computer; Name = $Name; Created = $false
            Password = $null; Groups = $null; Result = 'Already exists'
        }
        continue
    }

    # --- Password ---
    $plainPassword = $null
    $securePassword = $Password
    if (-not $securePassword) {
        $plainPassword  = New-StrongPassword
        $securePassword = ConvertTo-SecureString -String $plainPassword -AsPlainText -Force
    }

    if (-not $PSCmdlet.ShouldProcess("$computer\$Name", 'Create local user account')) {
        continue
    }

    $create = {
        param($AccountName, $Full, $Desc, $SecurePwd, $NeverExpires, $Expires, $Groups, $ForceChange)

        $userArgs = @{
            Name        = $AccountName
            Password    = $SecurePwd
            ErrorAction = 'Stop'
        }
        if ($Full)  { $userArgs.FullName    = $Full }
        if ($Desc)  { $userArgs.Description = $Desc }
        if ($NeverExpires) { $userArgs.PasswordNeverExpires = $true }
        if ($Expires)      { $userArgs.AccountExpires = $Expires }

        $user = New-LocalUser @userArgs

        $added = [System.Collections.Generic.List[string]]::new()
        foreach ($groupName in $Groups) {
            try {
                Add-LocalGroupMember -Group $groupName -Member $AccountName -ErrorAction Stop
                $added.Add($groupName)
            }
            catch {
                Write-Warning "Could not add '$AccountName' to group '$groupName': $($_.Exception.Message)"
            }
        }

        # Force a change at next logon by expiring the password now.
        if ($ForceChange -and -not $NeverExpires) {
            try {
                $adsiUser = [ADSI]"WinNT://$env:COMPUTERNAME/$AccountName,user"
                $adsiUser.PasswordExpired = 1
                $adsiUser.SetInfo()
            }
            catch { Write-Warning "Could not flag the password for change at next logon: $($_.Exception.Message)" }
        }

        [pscustomobject]@{
            SID    = $user.SID.Value
            Groups = ($added -join ', ')
        }
    }

    try {
        $expiresValue = if ($PSBoundParameters.ContainsKey('AccountExpires')) { $AccountExpires } else { $null }
        $forceChange  = -not $NoPasswordChangeAtLogon

        $result = if ($isLocal) {
            & $create $Name $FullName $Description $securePassword $PasswordNeverExpires.IsPresent $expiresValue $Group $forceChange
        }
        else {
            Invoke-Command -ComputerName $computer -ScriptBlock $create -ArgumentList `
                $Name, $FullName, $Description, $securePassword, $PasswordNeverExpires.IsPresent,
                $expiresValue, $Group, $forceChange -ErrorAction Stop
        }

        Write-Host "[$computer] Created local account '$Name'." -ForegroundColor Green

        [pscustomobject]@{
            ComputerName         = $computer
            Name                 = $Name
            FullName             = $FullName
            Description          = $Description
            Created              = $true
            Password             = $plainPassword
            Groups               = $result.Groups
            SID                  = $result.SID
            PasswordNeverExpires = $PasswordNeverExpires.IsPresent
            MustChangeAtLogon    = $forceChange -and -not $PasswordNeverExpires
            AccountExpires       = $expiresValue
            Result               = 'Created'
        }

        if ($plainPassword) {
            Write-Warning 'The generated password is in the output. Deliver it securely and clear your console history.'
        }
    }
    catch {
        Write-Warning "[$computer] Account creation failed: $($_.Exception.Message)"
        [pscustomobject]@{
            ComputerName = $computer; Name = $Name; Created = $false
            Password = $null; Groups = $null; Result = "Failed: $($_.Exception.Message)"
        }
    }
}
