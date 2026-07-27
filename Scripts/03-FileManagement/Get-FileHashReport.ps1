<#
.SYNOPSIS
    Creates or verifies a manifest of file hashes for integrity checking.

.DESCRIPTION
    In Create mode, walks a folder and writes a CSV manifest of relative paths, sizes and
    hashes. In Verify mode, re-hashes the files and reports anything modified, missing or
    newly added since the manifest was made. Useful for tamper detection and validating
    that a copy or transfer arrived intact.

.PARAMETER Path
    Folder to process.

.PARAMETER ManifestPath
    Manifest CSV to write or read. Defaults to .\file-manifest.csv.

.PARAMETER Mode
    Create or Verify. Default Create.

.PARAMETER Algorithm
    Hash algorithm. Default SHA256.

.PARAMETER Filter
    File filter, e.g. '*.dll'. Default '*'.

.EXAMPLE
    .\Get-FileHashReport.ps1 -Path C:\App -ManifestPath C:\App\baseline.csv

.EXAMPLE
    .\Get-FileHashReport.ps1 -Path C:\App -ManifestPath C:\App\baseline.csv -Mode Verify |
        Where-Object Status -ne 'Unchanged'

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$ManifestPath = (Join-Path (Get-Location) 'file-manifest.csv'),
    [ValidateSet('Create', 'Verify')][string]$Mode = 'Create',
    [ValidateSet('MD5', 'SHA1', 'SHA256', 'SHA384', 'SHA512')][string]$Algorithm = 'SHA256',
    [string]$Filter = '*'
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}

$root = (Resolve-Path -LiteralPath $Path).Path.TrimEnd('\', '/')

function Get-CurrentHashes {
    $files = Get-ChildItem -LiteralPath $Path -File -Filter $Filter -Recurse -Force -ErrorAction SilentlyContinue
    $i = 0
    foreach ($file in $files) {
        $i++
        Write-Progress -Activity "Hashing ($Algorithm)" -Status $file.Name `
            -PercentComplete (($i / [math]::Max($files.Count, 1)) * 100)
        try {
            [pscustomobject]@{
                RelativePath  = $file.FullName.Substring($root.Length).TrimStart('\', '/')
                SizeBytes     = $file.Length
                LastWriteTime = $file.LastWriteTime.ToString('o')
                Algorithm     = $Algorithm
                Hash          = (Get-FileHash -LiteralPath $file.FullName -Algorithm $Algorithm -ErrorAction Stop).Hash
            }
        }
        catch {
            Write-Warning "Could not hash '$($file.FullName)': $($_.Exception.Message)"
        }
    }
    Write-Progress -Activity "Hashing ($Algorithm)" -Completed
}

switch ($Mode) {
    'Create' {
        $manifest = @(Get-CurrentHashes)
        $manifest | Export-Csv -Path $ManifestPath -NoTypeInformation
        Write-Host "Manifest written: $ManifestPath ($($manifest.Count) files)" -ForegroundColor Green
        $manifest
    }

    'Verify' {
        if (-not (Test-Path -LiteralPath $ManifestPath)) {
            throw "Manifest not found: $ManifestPath"
        }

        $baseline = @{}
        Import-Csv -Path $ManifestPath | ForEach-Object { $baseline[$_.RelativePath] = $_ }

        $current = @{}
        Get-CurrentHashes | ForEach-Object { $current[$_.RelativePath] = $_ }

        $changed = 0
        foreach ($key in ($baseline.Keys + $current.Keys | Sort-Object -Unique)) {
            $old = $baseline[$key]
            $new = $current[$key]

            $status = if     (-not $new) { 'Missing' }
                      elseif (-not $old) { 'Added' }
                      elseif ($old.Hash -ne $new.Hash) { 'Modified' }
                      else { 'Unchanged' }

            if ($status -ne 'Unchanged') { $changed++ }

            [pscustomobject]@{
                RelativePath = $key
                Status       = $status
                BaselineHash = $old.Hash
                CurrentHash  = $new.Hash
                SizeBytes    = if ($new) { $new.SizeBytes } else { $old.SizeBytes }
            }
        }

        Write-Host "Verification complete: $changed difference(s) found." `
            -ForegroundColor $(if ($changed) { 'Yellow' } else { 'Green' })
    }
}
