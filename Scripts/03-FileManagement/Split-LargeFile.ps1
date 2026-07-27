<#
.SYNOPSIS
    Splits a large file into fixed-size chunks, or rejoins chunks back into the original.

.DESCRIPTION
    For moving files across media or transports with size limits. Split mode writes a set of
    numbered part files plus a small manifest recording the original name and hash; Join mode
    uses that manifest to reassemble and verify the result byte-for-byte.

.PARAMETER Path
    File to split, or any .part file / manifest from the set to join.

.PARAMETER Mode
    Split or Join. Default Split.

.PARAMETER ChunkSizeMB
    Size of each chunk in Split mode. Default 100.

.PARAMETER OutputPath
    Destination folder. Defaults to the source file's folder.

.EXAMPLE
    .\Split-LargeFile.ps1 -Path D:\backup.vhdx -ChunkSizeMB 500

.EXAMPLE
    .\Split-LargeFile.ps1 -Path D:\parts\backup.vhdx.manifest.json -Mode Join -OutputPath D:\restored

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [ValidateSet('Split', 'Join')][string]$Mode = 'Split',
    [ValidateRange(1, 102400)][int]$ChunkSizeMB = 100,
    [string]$OutputPath
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}

$sourceItem = Get-Item -LiteralPath $Path
if (-not $OutputPath) { $OutputPath = $sourceItem.DirectoryName }
if (-not (Test-Path -LiteralPath $OutputPath)) {
    New-Item -Path $OutputPath -ItemType Directory -Force | Out-Null
}

switch ($Mode) {

    'Split' {
        $chunkBytes  = $ChunkSizeMB * 1MB
        $totalChunks = [math]::Ceiling($sourceItem.Length / $chunkBytes)
        $originalHash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash

        Write-Host "Splitting '$($sourceItem.Name)' into $totalChunks chunk(s) of $ChunkSizeMB MB." -ForegroundColor Cyan

        $reader = [System.IO.File]::OpenRead($Path)
        $buffer = New-Object byte[] (4MB)
        $parts  = [System.Collections.Generic.List[string]]::new()

        try {
            for ($chunk = 1; $chunk -le $totalChunks; $chunk++) {
                $partName = '{0}.{1:d4}.part' -f $sourceItem.Name, $chunk
                $partPath = Join-Path $OutputPath $partName
                $writer   = [System.IO.File]::Create($partPath)
                $written  = 0L

                try {
                    while ($written -lt $chunkBytes) {
                        $toRead = [math]::Min($buffer.Length, $chunkBytes - $written)
                        $read   = $reader.Read($buffer, 0, $toRead)
                        if ($read -le 0) { break }
                        $writer.Write($buffer, 0, $read)
                        $written += $read
                    }
                }
                finally { $writer.Dispose() }

                $parts.Add($partName)
                Write-Progress -Activity 'Splitting' -Status $partName -PercentComplete (($chunk / $totalChunks) * 100)
            }
        }
        finally {
            $reader.Dispose()
            Write-Progress -Activity 'Splitting' -Completed
        }

        $manifestPath = Join-Path $OutputPath "$($sourceItem.Name).manifest.json"
        [pscustomobject]@{
            OriginalName = $sourceItem.Name
            OriginalSize = $sourceItem.Length
            SHA256       = $originalHash
            ChunkSizeMB  = $ChunkSizeMB
            Parts        = $parts
            CreatedOn    = (Get-Date).ToString('o')
        } | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $manifestPath -Encoding utf8

        [pscustomobject]@{
            Mode        = 'Split'
            Source      = $Path
            OutputPath  = $OutputPath
            ChunkCount  = $parts.Count
            Manifest    = $manifestPath
            OriginalHash= $originalHash
        }
    }

    'Join' {
        $manifestPath = if ($Path -like '*.manifest.json') { $Path }
                        else { Join-Path $sourceItem.DirectoryName (($sourceItem.Name -replace '\.\d{4}\.part$', '') + '.manifest.json') }

        if (-not (Test-Path -LiteralPath $manifestPath)) {
            throw "Manifest not found: $manifestPath. The manifest must sit alongside the .part files."
        }

        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        $partDir  = Split-Path -Path $manifestPath -Parent
        $target   = Join-Path $OutputPath $manifest.OriginalName

        Write-Host "Rejoining $($manifest.Parts.Count) part(s) into '$target'." -ForegroundColor Cyan

        $writer = [System.IO.File]::Create($target)
        try {
            $n = 0
            foreach ($part in $manifest.Parts) {
                $n++
                $partPath = Join-Path $partDir $part
                if (-not (Test-Path -LiteralPath $partPath)) {
                    throw "Missing part: $part"
                }
                $bytes = [System.IO.File]::ReadAllBytes($partPath)
                $writer.Write($bytes, 0, $bytes.Length)
                Write-Progress -Activity 'Joining' -Status $part -PercentComplete (($n / $manifest.Parts.Count) * 100)
            }
        }
        finally {
            $writer.Dispose()
            Write-Progress -Activity 'Joining' -Completed
        }

        $newHash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
        $verified = ($newHash -eq $manifest.SHA256)

        if ($verified) { Write-Host 'Hash verified: file is identical to the original.' -ForegroundColor Green }
        else           { Write-Warning 'Hash MISMATCH - the rejoined file does not match the original.' }

        [pscustomobject]@{
            Mode         = 'Join'
            OutputFile   = $target
            SizeMB       = [math]::Round((Get-Item -LiteralPath $target).Length / 1MB, 2)
            ExpectedHash = $manifest.SHA256
            ActualHash   = $newHash
            Verified     = $verified
        }
    }
}
