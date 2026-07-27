<#
.SYNOPSIS
    Compares two folders and reports or applies the differences.

.DESCRIPTION
    Builds a relative-path index of both trees and classifies every file as identical,
    changed, only-in-source or only-in-destination. Comparison is by size and timestamp by
    default, or by hash with -UseHash. Nothing is written unless -Apply is specified.

.PARAMETER Source
    Source folder.

.PARAMETER Destination
    Destination folder.

.PARAMETER UseHash
    Compare file contents by hash rather than size and last write time. Slower but exact.

.PARAMETER Apply
    Copy new and changed files to the destination.

.PARAMETER RemoveOrphans
    When used with -Apply, delete destination files that no longer exist in the source.

.EXAMPLE
    .\Sync-Folders.ps1 -Source C:\Projects -Destination E:\Projects

.EXAMPLE
    .\Sync-Folders.ps1 -Source C:\Projects -Destination E:\Projects -Apply -RemoveOrphans -WhatIf

.NOTES
    Part of the PowerShell Tool Box. Always run without -Apply first to review the plan.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Destination,
    [switch]$UseHash,
    [switch]$Apply,
    [switch]$RemoveOrphans
)

foreach ($path in @($Source, $Destination)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Folder not found: $path"
    }
}

function Get-FileIndex {
    param([string]$Root)
    $index = @{}
    $rootFull = (Resolve-Path -LiteralPath $Root).Path.TrimEnd('\', '/')
    Get-ChildItem -LiteralPath $Root -File -Recurse -Force -ErrorAction SilentlyContinue |
        ForEach-Object {
            $relative = $_.FullName.Substring($rootFull.Length).TrimStart('\', '/')
            $index[$relative] = $_
        }
    $index
}

Write-Verbose 'Indexing source...'
$sourceIndex = Get-FileIndex -Root $Source
Write-Verbose 'Indexing destination...'
$destIndex   = Get-FileIndex -Root $Destination

$allKeys = ($sourceIndex.Keys + $destIndex.Keys) | Sort-Object -Unique

foreach ($key in $allKeys) {
    $src = $sourceIndex[$key]
    $dst = $destIndex[$key]

    $status = if     (-not $dst) { 'OnlyInSource' }
              elseif (-not $src) { 'OnlyInDestination' }
              elseif ($UseHash) {
                  $sHash = (Get-FileHash -LiteralPath $src.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
                  $dHash = (Get-FileHash -LiteralPath $dst.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
                  if ($sHash -eq $dHash) { 'Identical' } else { 'Different' }
              }
              elseif ($src.Length -ne $dst.Length -or
                      [math]::Abs(($src.LastWriteTimeUtc - $dst.LastWriteTimeUtc).TotalSeconds) -gt 2) { 'Different' }
              else { 'Identical' }

    $action = 'None'

    if ($Apply) {
        switch ($status) {
            { $_ -in 'OnlyInSource', 'Different' } {
                $targetPath = Join-Path $Destination $key
                if ($PSCmdlet.ShouldProcess($targetPath, "Copy from source ($status)")) {
                    $parent = Split-Path -Path $targetPath -Parent
                    if (-not (Test-Path -LiteralPath $parent)) {
                        New-Item -Path $parent -ItemType Directory -Force | Out-Null
                    }
                    try {
                        Copy-Item -LiteralPath $src.FullName -Destination $targetPath -Force -ErrorAction Stop
                        $action = 'Copied'
                    }
                    catch {
                        Write-Warning "Copy failed for '$key': $($_.Exception.Message)"
                        $action = 'CopyFailed'
                    }
                }
            }
            'OnlyInDestination' {
                if ($RemoveOrphans -and $PSCmdlet.ShouldProcess($dst.FullName, 'Delete orphaned file')) {
                    try {
                        Remove-Item -LiteralPath $dst.FullName -Force -ErrorAction Stop
                        $action = 'Deleted'
                    }
                    catch {
                        Write-Warning "Delete failed for '$key': $($_.Exception.Message)"
                        $action = 'DeleteFailed'
                    }
                }
            }
        }
    }

    [pscustomobject]@{
        RelativePath  = $key
        Status        = $status
        Action        = $action
        SourceSizeKB  = if ($src) { [math]::Round($src.Length / 1KB, 2) } else { $null }
        DestSizeKB    = if ($dst) { [math]::Round($dst.Length / 1KB, 2) } else { $null }
        SourceModified= $src.LastWriteTime
        DestModified  = $dst.LastWriteTime
    }
}
