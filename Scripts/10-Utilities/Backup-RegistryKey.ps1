<#
.SYNOPSIS
    Exports registry keys to .reg files before you change them.

.DESCRIPTION
    Takes a snapshot of one or more registry keys so a bad change can be undone. Supports
    common preset scopes, verifies each export produced a non-empty file, and writes a
    manifest describing what was captured and how to restore it.

.PARAMETER Path
    Folder to write the backups to.

.PARAMETER Key
    Registry keys to export, e.g. 'HKLM:\SOFTWARE\Contoso'.

.PARAMETER Preset
    Export a predefined set instead: UserSettings, Network, Startup, Policies, Services,
    InstalledSoftware.

.PARAMETER Compress
    Zip the exported files when finished.

.EXAMPLE
    .\Backup-RegistryKey.ps1 -Path D:\RegBackup -Key 'HKLM:\SOFTWARE\Contoso'

.EXAMPLE
    .\Backup-RegistryKey.ps1 -Path D:\RegBackup -Preset Startup,Policies -Compress

.NOTES
    Part of the PowerShell Tool Box. Requires elevation for HKLM keys. Restore by running
    the .reg file, or: reg import "file.reg"
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Path,
    [string[]]$Key,
    [ValidateSet('UserSettings', 'Network', 'Startup', 'Policies', 'Services', 'InstalledSoftware')]
    [string[]]$Preset,
    [switch]$Compress
)

if (-not $Key -and -not $Preset) {
    throw 'Specify -Key, -Preset, or both.'
}

$presetKeys = @{
    UserSettings = @(
        'HKCU\Control Panel\Desktop'
        'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    )
    Network = @(
        'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings'
        'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    )
    Startup = @(
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    )
    Policies = @(
        'HKLM\SOFTWARE\Policies'
        'HKCU\SOFTWARE\Policies'
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies'
    )
    Services = @(
        'HKLM\SYSTEM\CurrentControlSet\Services'
    )
    InstalledSoftware = @(
        'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
        'HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )
}

if (-not (Test-Path -LiteralPath $Path)) {
    if ($PSCmdlet.ShouldProcess($Path, 'Create backup folder')) {
        New-Item -Path $Path -ItemType Directory -Force | Out-Null
    }
}

# Normalise PowerShell drive syntax (HKLM:\) to reg.exe syntax (HKLM\).
$targets = [System.Collections.Generic.List[string]]::new()
foreach ($k in $Key) {
    $targets.Add(($k -replace '^HKLM:\\', 'HKLM\' -replace '^HKCU:\\', 'HKCU\' `
                     -replace '^HKCR:\\', 'HKCR\' -replace '^HKU:\\', 'HKU\'))
}
foreach ($p in $Preset) {
    foreach ($k in $presetKeys[$p]) { $targets.Add($k) }
}

$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$results = [System.Collections.Generic.List[object]]::new()

foreach ($target in ($targets | Sort-Object -Unique)) {

    # Verify the key exists before trying to export it.
    $psPath = $target -replace '^HKLM\\', 'HKLM:\' -replace '^HKCU\\', 'HKCU:\' `
                      -replace '^HKCR\\', 'HKCR:\' -replace '^HKU\\', 'HKU:\'

    if (-not (Test-Path -Path $psPath -ErrorAction SilentlyContinue)) {
        Write-Warning "Key not found, skipping: $target"
        $results.Add([pscustomobject]@{
            Key = $target; File = $null; SizeKB = 0; Success = $false; Note = 'Key does not exist'
        })
        continue
    }

    $safeName = ($target -replace '[\\:]', '_' -replace '\s', '')
    $file = Join-Path $Path "$safeName-$stamp.reg"

    if (-not $PSCmdlet.ShouldProcess($target, "Export to $file")) { continue }

    try {
        $output = & reg.exe export $target $file /y 2>&1 | Out-String

        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $file)) {
            $size = (Get-Item -LiteralPath $file).Length
            $success = $size -gt 0

            $results.Add([pscustomobject]@{
                Key     = $target
                File    = $file
                SizeKB  = [math]::Round($size / 1KB, 2)
                Success = $success
                Note    = if ($success) { 'Exported' } else { 'Export produced an empty file' }
            })

            if ($success) { Write-Host "  Exported $target" -ForegroundColor Green }
        }
        else {
            $results.Add([pscustomobject]@{
                Key = $target; File = $null; SizeKB = 0; Success = $false
                Note = "reg.exe exit code $LASTEXITCODE : $($output.Trim())"
            })
            Write-Warning "  Export failed for $target"
        }
    }
    catch {
        $results.Add([pscustomobject]@{
            Key = $target; File = $null; SizeKB = 0; Success = $false; Note = $_.Exception.Message
        })
    }
}

# --- Manifest ------------------------------------------------------------------
$successful = @($results | Where-Object Success)
if ($successful.Count) {
    $manifest = @"
Registry backup
===============
Computer   : $env:COMPUTERNAME
User       : $env:USERNAME
Exported   : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
Keys       : $($successful.Count) of $($results.Count) exported successfully
Total size : $([math]::Round((($successful | Measure-Object -Property SizeKB -Sum).Sum), 2)) KB

Keys captured:
$(($successful | ForEach-Object { "  $($_.Key)  ->  $(Split-Path -Path $_.File -Leaf)" }) -join "`n")

To restore a key, run from an elevated prompt:
    reg import "<file>.reg"

Importing overwrites the current values under that key. Values added since the
export will remain, because a .reg import merges rather than replaces.
"@
    $manifestPath = Join-Path $Path "manifest-$stamp.txt"
    $manifest | Set-Content -LiteralPath $manifestPath -Encoding utf8
    Write-Host "Manifest: $manifestPath" -ForegroundColor Cyan
}

# --- Optional compression ------------------------------------------------------
if ($Compress -and $successful.Count) {
    $zipPath = Join-Path $Path "registry-backup-$stamp.zip"
    if ($PSCmdlet.ShouldProcess($zipPath, 'Compress exported files')) {
        try {
            $toCompress = @($successful.File) + @(Join-Path $Path "manifest-$stamp.txt") |
                Where-Object { $_ -and (Test-Path -LiteralPath $_) }

            Compress-Archive -LiteralPath $toCompress -DestinationPath $zipPath -Force -ErrorAction Stop
            $toCompress | Remove-Item -Force -ErrorAction SilentlyContinue
            Write-Host "Compressed to: $zipPath" -ForegroundColor Green
        }
        catch { Write-Warning "Compression failed: $($_.Exception.Message)" }
    }
}

$results

Write-Host ("`n{0} of {1} key(s) exported to {2}" -f $successful.Count, $results.Count, $Path) -ForegroundColor Cyan
