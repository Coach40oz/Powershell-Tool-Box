<#
.SYNOPSIS
    Lists everything configured to start automatically, with signature verification.

.DESCRIPTION
    Collects autostart entries from the Run keys, Startup folders, scheduled tasks and
    auto-start services, then checks the Authenticode signature of each executable.
    Unsigned binaries starting from a user-writable location are the classic persistence
    pattern, so those are flagged.

.PARAMETER ComputerName
    Computer to inspect. Defaults to the local machine.

.PARAMETER UnsignedOnly
    Return only entries whose binary is unsigned or has an invalid signature.

.PARAMETER IncludeServices
    Also include automatic-start services. Off by default because of the volume.

.EXAMPLE
    .\Get-AutorunEntries.ps1 -UnsignedOnly

.EXAMPLE
    .\Get-AutorunEntries.ps1 | Where-Object Suspicious | Format-List

.NOTES
    Part of the PowerShell Tool Box. Defensive triage aid; run elevated for full coverage.
    A valid signature is not proof of safety, and unsigned is not proof of malice - this
    narrows where to look.
#>
[CmdletBinding()]
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [switch]$UnsignedOnly,
    [switch]$IncludeServices
)

$collect = {
    param($WithServices)

    function Get-BinaryPath {
        param([string]$CommandLine)
        if (-not $CommandLine) { return $null }
        $trimmed = $CommandLine.Trim()
        if ($trimmed.StartsWith('"')) {
            $end = $trimmed.IndexOf('"', 1)
            if ($end -gt 0) { return $trimmed.Substring(1, $end - 1) }
        }
        # Unquoted: take everything up to the first .exe / .dll / .cmd / .bat
        if ($trimmed -match '^(.+?\.(exe|dll|cmd|bat|com|scr))\b') { return $Matches[1] }
        ($trimmed -split ' ')[0]
    }

    function Test-Signature {
        param([string]$FilePath)
        if (-not $FilePath -or -not (Test-Path -LiteralPath $FilePath -ErrorAction SilentlyContinue)) {
            return [pscustomobject]@{ Status = 'FileNotFound'; Signer = $null }
        }
        try {
            $sig = Get-AuthenticodeSignature -LiteralPath $FilePath -ErrorAction Stop
            [pscustomobject]@{
                Status = $sig.Status.ToString()
                Signer = $sig.SignerCertificate.Subject
            }
        }
        catch { [pscustomobject]@{ Status = 'CheckFailed'; Signer = $null } }
    }

    $entries = [System.Collections.Generic.List[object]]::new()

    # --- Registry Run keys ---
    $runKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    )

    foreach ($key in $runKeys) {
        if (-not (Test-Path -Path $key)) { continue }
        $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -like 'PS*') { continue }
            if ($key -like '*Winlogon' -and $prop.Name -notin 'Shell', 'Userinit') { continue }
            $entries.Add([pscustomobject]@{
                Type = 'Registry'; Location = $key; Name = $prop.Name; Command = [string]$prop.Value
            })
        }
    }

    # --- Startup folders ---
    $startupFolders = @(
        [Environment]::GetFolderPath('CommonStartup')
        [Environment]::GetFolderPath('Startup')
    )
    foreach ($folder in $startupFolders) {
        if (-not $folder -or -not (Test-Path -LiteralPath $folder)) { continue }
        Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue | ForEach-Object {
            $entries.Add([pscustomobject]@{
                Type = 'StartupFolder'; Location = $folder; Name = $_.Name; Command = $_.FullName
            })
        }
    }

    # --- Scheduled tasks that trigger at logon or boot ---
    try {
        Get-ScheduledTask -ErrorAction Stop |
            Where-Object { $_.State -ne 'Disabled' -and
                           ($_.Triggers.CimClass.CimClassName -match 'Logon|Boot|Startup') } |
            ForEach-Object {
                $action = $_.Actions | Where-Object { $_.Execute } | Select-Object -First 1
                if ($action) {
                    $entries.Add([pscustomobject]@{
                        Type = 'ScheduledTask'; Location = $_.TaskPath; Name = $_.TaskName
                        Command = "$($action.Execute) $($action.Arguments)".Trim()
                    })
                }
            }
    }
    catch { Write-Warning "Scheduled task enumeration failed: $($_.Exception.Message)" }

    # --- Automatic services ---
    if ($WithServices) {
        Get-CimInstance -ClassName Win32_Service -Filter "StartMode='Auto'" -ErrorAction SilentlyContinue |
            ForEach-Object {
                $entries.Add([pscustomobject]@{
                    Type = 'Service'; Location = 'Services'; Name = $_.Name; Command = $_.PathName
                })
            }
    }

    # --- Enrich ---
    $userWritable = @($env:TEMP, $env:APPDATA, $env:LOCALAPPDATA, "$env:PUBLIC", "$env:SystemDrive\Users") |
        Where-Object { $_ }

    foreach ($entry in $entries) {
        $binary = Get-BinaryPath -CommandLine $entry.Command
        $sig    = Test-Signature -FilePath $binary

        $inUserWritable = $false
        foreach ($path in $userWritable) {
            if ($binary -and $binary -like "$path*") { $inUserWritable = $true; break }
        }

        $suspicious = ($sig.Status -notin 'Valid', 'FileNotFound') -and $inUserWritable

        [pscustomobject]@{
            ComputerName    = $env:COMPUTERNAME
            Type            = $entry.Type
            Name            = $entry.Name
            Location        = $entry.Location
            Command         = $entry.Command
            BinaryPath      = $binary
            SignatureStatus = $sig.Status
            Signer          = $sig.Signer
            UserWritablePath= $inUserWritable
            Suspicious      = $suspicious
            Note            = if ($suspicious) { 'Unsigned binary in a user-writable path - review this one' }
                              elseif ($sig.Status -eq 'FileNotFound') { 'Referenced file is missing - stale entry' }
                              else { $null }
        }
    }
}

try {
    $results = if ($ComputerName -eq $env:COMPUTERNAME -or $ComputerName -eq 'localhost') {
        & $collect $IncludeServices.IsPresent
    }
    else {
        Invoke-Command -ComputerName $ComputerName -ScriptBlock $collect `
            -ArgumentList $IncludeServices.IsPresent -ErrorAction Stop
    }
}
catch {
    throw "[$ComputerName] Autorun collection failed: $($_.Exception.Message)"
}

if ($UnsignedOnly) {
    $results | Where-Object { $_.SignatureStatus -notin 'Valid' }
}
else {
    $results
}
