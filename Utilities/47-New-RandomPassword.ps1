<#
.SYNOPSIS
    Generates secure random passwords.
.DESCRIPTION
    Creates passwords meeting complexity requirements with configurable length and character sets.
.PARAMETER Length
    Password length. Default 16.
.PARAMETER Count
    Number of passwords to generate. Default 1.
.PARAMETER ExcludeAmbiguous
    Exclude ambiguous characters (0, O, l, 1, I).
.EXAMPLE
    .\47-New-RandomPassword.ps1
    .\47-New-RandomPassword.ps1 -Length 24 -Count 5
#>

param(
    [int]$Length = 16,
    [int]$Count = 1,
    [switch]$ExcludeAmbiguous
)

$upper   = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'
$lower   = 'abcdefghijklmnopqrstuvwxyz'
$digits  = '0123456789'
$special = '!@#$%^&*()-_=+[]{}|;:,.<>?'

if ($ExcludeAmbiguous) {
    $upper  = $upper -replace '[OI]', ''
    $lower  = $lower -replace '[l]', ''
    $digits = $digits -replace '[01]', ''
}

$allChars = $upper + $lower + $digits + $special

for ($i = 0; $i -lt $Count; $i++) {
    # Ensure at least one of each type
    $password = @(
        $upper[(Get-Random -Maximum $upper.Length)]
        $lower[(Get-Random -Maximum $lower.Length)]
        $digits[(Get-Random -Maximum $digits.Length)]
        $special[(Get-Random -Maximum $special.Length)]
    )

    # Fill remaining length
    for ($j = $password.Count; $j -lt $Length; $j++) {
        $password += $allChars[(Get-Random -Maximum $allChars.Length)]
    }

    # Shuffle
    $password = ($password | Get-Random -Count $password.Count) -join ''
    Write-Output $password
}
