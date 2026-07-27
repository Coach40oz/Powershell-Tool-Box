<#
.SYNOPSIS
    Reports the effective password and lockout policy and compares it to a baseline.

.DESCRIPTION
    Retrieves the domain password policy (or the local policy on a workgroup machine),
    including any fine-grained password policies, and scores each setting against a
    configurable baseline so gaps are obvious.

.PARAMETER Domain
    Query the domain policy. Default on a domain-joined machine.

.PARAMETER Local
    Query the local security policy instead of the domain policy.

.PARAMETER MinimumLength
    Baseline minimum password length. Default 14.

.PARAMETER MaximumAgeDays
    Baseline maximum password age. Default 365. Set to 0 if your policy is no expiry.

.PARAMETER LockoutThreshold
    Baseline lockout threshold. Default 10.

.EXAMPLE
    .\Get-PasswordPolicyReport.ps1

.EXAMPLE
    .\Get-PasswordPolicyReport.ps1 -Local -MinimumLength 12

.NOTES
    Part of the PowerShell Tool Box. Domain queries need the ActiveDirectory module (RSAT).
    The defaults follow current NIST-style guidance (longer passwords, less frequent forced
    rotation); adjust them to your own standard rather than treating them as authoritative.
#>
[CmdletBinding()]
param(
    [switch]$Domain,
    [switch]$Local,
    [int]$MinimumLength = 14,
    [int]$MaximumAgeDays = 365,
    [int]$LockoutThreshold = 10
)

function New-PolicyCheck {
    param($Scope, $Setting, $Value, $Baseline, $Compliant, $Note)
    [pscustomobject]@{
        Scope     = $Scope
        Setting   = $Setting
        Value     = $Value
        Baseline  = $Baseline
        Compliant = $Compliant
        Note      = $Note
        CheckedOn = Get-Date
    }
}

$useDomain = $Domain -or (-not $Local -and (Get-CimInstance Win32_ComputerSystem).PartOfDomain)

if ($useDomain) {
    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw 'The ActiveDirectory module is required for domain policy. Install RSAT or use -Local.'
    }
    Import-Module ActiveDirectory -ErrorAction Stop

    $policy = Get-ADDefaultDomainPasswordPolicy -ErrorAction Stop
    $scope  = "Domain: $((Get-ADDomain).DNSRoot)"

    New-PolicyCheck -Scope $scope -Setting 'Minimum password length' -Value $policy.MinPasswordLength `
        -Baseline $MinimumLength -Compliant ($policy.MinPasswordLength -ge $MinimumLength) `
        -Note $(if ($policy.MinPasswordLength -lt $MinimumLength) { 'Shorter than baseline' } else { $null })

    New-PolicyCheck -Scope $scope -Setting 'Password complexity' -Value $policy.ComplexityEnabled `
        -Baseline $true -Compliant $policy.ComplexityEnabled `
        -Note $(if (-not $policy.ComplexityEnabled) { 'Complexity requirement is off' } else { $null })

    $maxAgeDays = $policy.MaxPasswordAge.Days
    New-PolicyCheck -Scope $scope -Setting 'Maximum password age (days)' -Value $maxAgeDays `
        -Baseline $MaximumAgeDays `
        -Compliant ($MaximumAgeDays -eq 0 -or ($maxAgeDays -gt 0 -and $maxAgeDays -le $MaximumAgeDays)) `
        -Note $(if ($maxAgeDays -eq 0) { 'Passwords never expire' } else { $null })

    New-PolicyCheck -Scope $scope -Setting 'Minimum password age (days)' -Value $policy.MinPasswordAge.Days `
        -Baseline 1 -Compliant ($policy.MinPasswordAge.Days -ge 1) `
        -Note $(if ($policy.MinPasswordAge.Days -lt 1) { 'Users can cycle straight back to an old password' } else { $null })

    New-PolicyCheck -Scope $scope -Setting 'Password history count' -Value $policy.PasswordHistoryCount `
        -Baseline 24 -Compliant ($policy.PasswordHistoryCount -ge 24) -Note $null

    New-PolicyCheck -Scope $scope -Setting 'Lockout threshold' -Value $policy.LockoutThreshold `
        -Baseline $LockoutThreshold `
        -Compliant ($policy.LockoutThreshold -gt 0 -and $policy.LockoutThreshold -le $LockoutThreshold) `
        -Note $(if ($policy.LockoutThreshold -eq 0) { 'No lockout - unlimited password guessing' } else { $null })

    New-PolicyCheck -Scope $scope -Setting 'Lockout duration (minutes)' -Value $policy.LockoutDuration.TotalMinutes `
        -Baseline 15 -Compliant ($policy.LockoutDuration.TotalMinutes -ge 15) -Note $null

    New-PolicyCheck -Scope $scope -Setting 'Reversible encryption' -Value $policy.ReversibleEncryptionEnabled `
        -Baseline $false -Compliant (-not $policy.ReversibleEncryptionEnabled) `
        -Note $(if ($policy.ReversibleEncryptionEnabled) { 'Passwords stored recoverably - disable this' } else { $null })

    # --- Fine-grained policies ---
    try {
        foreach ($fgpp in (Get-ADFineGrainedPasswordPolicy -Filter * -ErrorAction Stop)) {
            $fgScope = "FGPP: $($fgpp.Name) (precedence $($fgpp.Precedence))"
            New-PolicyCheck -Scope $fgScope -Setting 'Minimum password length' -Value $fgpp.MinPasswordLength `
                -Baseline $MinimumLength -Compliant ($fgpp.MinPasswordLength -ge $MinimumLength) `
                -Note "Applies to: $(($fgpp.AppliesTo | ForEach-Object { ($_ -split ',')[0] -replace 'CN=','' }) -join ', ')"

            New-PolicyCheck -Scope $fgScope -Setting 'Lockout threshold' -Value $fgpp.LockoutThreshold `
                -Baseline $LockoutThreshold `
                -Compliant ($fgpp.LockoutThreshold -gt 0 -and $fgpp.LockoutThreshold -le $LockoutThreshold) -Note $null
        }
    }
    catch { Write-Verbose "No fine-grained policies readable: $($_.Exception.Message)" }
}
else {
    # --- Local policy via net accounts ---
    $scope = "Local: $env:COMPUTERNAME"
    $output = net accounts 2>&1

    function Get-NetAccountsValue {
        param([string]$Label)
        $line = $output | Select-String -Pattern "^$Label\s*:\s*(.+)$" | Select-Object -First 1
        if ($line) { $line.Matches[0].Groups[1].Value.Trim() } else { $null }
    }

    $minLength = Get-NetAccountsValue 'Minimum password length'
    $maxAge    = Get-NetAccountsValue 'Maximum password age \(days\)'
    $minAge    = Get-NetAccountsValue 'Minimum password age \(days\)'
    $history   = Get-NetAccountsValue 'Length of password history maintained'
    $threshold = Get-NetAccountsValue 'Lockout threshold'
    $duration  = Get-NetAccountsValue 'Lockout duration \(minutes\)'

    $minLengthNum = if ($minLength -match '^\d+$') { [int]$minLength } else { 0 }
    New-PolicyCheck -Scope $scope -Setting 'Minimum password length' -Value $minLength `
        -Baseline $MinimumLength -Compliant ($minLengthNum -ge $MinimumLength) -Note $null

    New-PolicyCheck -Scope $scope -Setting 'Maximum password age (days)' -Value $maxAge `
        -Baseline $MaximumAgeDays -Compliant ($maxAge -eq 'Unlimited' -and $MaximumAgeDays -eq 0) `
        -Note $(if ($maxAge -eq 'Unlimited') { 'Passwords never expire' } else { $null })

    New-PolicyCheck -Scope $scope -Setting 'Minimum password age (days)' -Value $minAge `
        -Baseline 1 -Compliant ($minAge -match '^\d+$' -and [int]$minAge -ge 1) -Note $null

    New-PolicyCheck -Scope $scope -Setting 'Password history count' -Value $history `
        -Baseline 24 -Compliant ($history -match '^\d+$' -and [int]$history -ge 24) -Note $null

    New-PolicyCheck -Scope $scope -Setting 'Lockout threshold' -Value $threshold `
        -Baseline $LockoutThreshold `
        -Compliant ($threshold -match '^\d+$' -and [int]$threshold -gt 0 -and [int]$threshold -le $LockoutThreshold) `
        -Note $(if ($threshold -eq 'Never') { 'No lockout configured' } else { $null })

    New-PolicyCheck -Scope $scope -Setting 'Lockout duration (minutes)' -Value $duration `
        -Baseline 15 -Compliant ($duration -match '^\d+$' -and [int]$duration -ge 15) -Note $null
}
