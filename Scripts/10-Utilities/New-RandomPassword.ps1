<#
.SYNOPSIS
    Generates strong random passwords or passphrases.

.DESCRIPTION
    Uses the cryptographic random number generator rather than Get-Random, which is not
    suitable for secrets. Supports character-based passwords with guaranteed complexity, and
    word-based passphrases, which are easier to type and read out over the phone.

.PARAMETER Length
    Password length. Default 20.

.PARAMETER Count
    How many to generate. Default 1.

.PARAMETER Passphrase
    Generate a word-based passphrase instead of a character string.

.PARAMETER WordCount
    Number of words in a passphrase. Default 4.

.PARAMETER Separator
    Character between passphrase words. Default '-'.

.PARAMETER NoSymbols
    Exclude symbols. Useful for systems that reject them.

.PARAMETER NoAmbiguous
    Exclude characters that look alike (0/O, 1/l/I). Default on.

.PARAMETER AsSecureString
    Return SecureString objects rather than plain text.

.EXAMPLE
    .\New-RandomPassword.ps1

.EXAMPLE
    .\New-RandomPassword.ps1 -Count 10 -Length 24 -NoSymbols

.EXAMPLE
    .\New-RandomPassword.ps1 -Passphrase -WordCount 5

.NOTES
    Part of the PowerShell Tool Box. Plain-text output lands in your console history; use
    -AsSecureString when the value is going straight into another cmdlet.
#>
[CmdletBinding(DefaultParameterSetName = 'Characters')]
param(
    [Parameter(ParameterSetName = 'Characters')]
    [ValidateRange(8, 256)][int]$Length = 20,

    [ValidateRange(1, 1000)][int]$Count = 1,

    [Parameter(ParameterSetName = 'Passphrase', Mandatory)][switch]$Passphrase,
    [Parameter(ParameterSetName = 'Passphrase')][ValidateRange(2, 12)][int]$WordCount = 4,
    [Parameter(ParameterSetName = 'Passphrase')][string]$Separator = '-',

    [Parameter(ParameterSetName = 'Characters')][switch]$NoSymbols,
    [Parameter(ParameterSetName = 'Characters')][bool]$NoAmbiguous = $true,

    [switch]$AsSecureString
)

# Cryptographic RNG: Get-Random is seeded predictably and is not safe for secrets.
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()

function Get-SecureRandomInt {
    param([int]$Maximum)
    $bytes = [byte[]]::new(4)
    $rng.GetBytes($bytes)
    $value = [BitConverter]::ToUInt32($bytes, 0)
    [int]($value % $Maximum)
}

function Get-ShuffledString {
    param([char[]]$Characters)
    # Fisher-Yates using the cryptographic RNG.
    for ($i = $Characters.Length - 1; $i -gt 0; $i--) {
        $j = Get-SecureRandomInt -Maximum ($i + 1)
        $temp = $Characters[$i]
        $Characters[$i] = $Characters[$j]
        $Characters[$j] = $temp
    }
    -join $Characters
}

$wordList = @(
    'anchor','basket','candle','dolphin','ember','falcon','garden','harbor','island','jacket'
    'kettle','lantern','meadow','nectar','orchid','pebble','quartz','ribbon','summit','timber'
    'umbrella','valley','walnut','yonder','zephyr','bridge','copper','dagger','engine','forest'
    'glacier','hammer','indigo','junction','kernel','lattice','marble','nomad','oyster','prism'
    'quiver','rocket','saddle','tunnel','urchin','vessel','willow','beacon','cactus','domino'
)

try {
    for ($n = 1; $n -le $Count; $n++) {

        $secret = if ($Passphrase) {
            $words = for ($w = 0; $w -lt $WordCount; $w++) {
                $word = $wordList[(Get-SecureRandomInt -Maximum $wordList.Count)]
                # Capitalise one word and append digits so it satisfies complexity rules.
                if ($w -eq 0) { (Get-Culture).TextInfo.ToTitleCase($word) } else { $word }
            }
            ($words -join $Separator) + $Separator + (Get-SecureRandomInt -Maximum 100).ToString('00')
        }
        else {
            $upper   = if ($NoAmbiguous) { 'ABCDEFGHJKLMNPQRSTUVWXYZ' } else { 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' }
            $lower   = if ($NoAmbiguous) { 'abcdefghijkmnopqrstuvwxyz' } else { 'abcdefghijklmnopqrstuvwxyz' }
            $digits  = if ($NoAmbiguous) { '23456789' } else { '0123456789' }
            $symbols = if ($NoSymbols)   { '' } else { '!@#$%^&*()-_=+[]{}' }

            $pool = $upper + $lower + $digits + $symbols

            # Guarantee at least one from each required class.
            $required = [System.Collections.Generic.List[char]]::new()
            $required.Add($upper[(Get-SecureRandomInt -Maximum $upper.Length)])
            $required.Add($lower[(Get-SecureRandomInt -Maximum $lower.Length)])
            $required.Add($digits[(Get-SecureRandomInt -Maximum $digits.Length)])
            if ($symbols) { $required.Add($symbols[(Get-SecureRandomInt -Maximum $symbols.Length)]) }

            for ($i = $required.Count; $i -lt $Length; $i++) {
                $required.Add($pool[(Get-SecureRandomInt -Maximum $pool.Length)])
            }

            Get-ShuffledString -Characters $required.ToArray()
        }

        # Rough entropy estimate, for the audit trail.
        $entropy = if ($Passphrase) {
            [math]::Round(($WordCount * [math]::Log($wordList.Count, 2)) + [math]::Log(100, 2), 1)
        }
        else {
            $poolSize = 26 + 26 + 10 + $(if ($NoSymbols) { 0 } else { 18 })
            [math]::Round($Length * [math]::Log($poolSize, 2), 1)
        }

        if ($AsSecureString) {
            ConvertTo-SecureString -String $secret -AsPlainText -Force
        }
        else {
            [pscustomobject]@{
                Password    = $secret
                Length      = $secret.Length
                Type        = if ($Passphrase) { 'Passphrase' } else { 'Random characters' }
                EntropyBits = $entropy
                Strength    = if ($entropy -ge 100) { 'Very strong' }
                              elseif ($entropy -ge 75) { 'Strong' }
                              elseif ($entropy -ge 60) { 'Adequate' }
                              else { 'Weak - increase the length' }
                GeneratedOn = Get-Date
            }
        }
    }
}
finally {
    $rng.Dispose()
}
