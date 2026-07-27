<#
.SYNOPSIS
    Searches file contents for a pattern and reports every match with context.

.DESCRIPTION
    A grep for Windows admins: searches recursively, skips binaries and oversized files,
    supports regex or literal matching, and can show surrounding lines. Returns objects so
    you can filter, group or export the results.

.PARAMETER Pattern
    Text or regular expression to search for.

.PARAMETER Path
    Root folder to search. Defaults to the current directory.

.PARAMETER Include
    File patterns to include, e.g. '*.ps1','*.config'. Default all files.

.PARAMETER Exclude
    File patterns to skip.

.PARAMETER SimpleMatch
    Treat the pattern as literal text rather than a regex.

.PARAMETER CaseSensitive
    Make the match case sensitive.

.PARAMETER Context
    Lines of context to show either side of each match. Default 0.

.PARAMETER MaxFileSizeMB
    Skip files larger than this. Default 50.

.EXAMPLE
    .\Find-TextInFiles.ps1 -Pattern 'ConnectionString' -Path C:\inetpub -Include *.config

.EXAMPLE
    .\Find-TextInFiles.ps1 -Pattern 'password\s*=' -Context 2 | Format-List

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)][string]$Pattern,
    [string]$Path = (Get-Location).Path,
    [string[]]$Include = @('*'),
    [string[]]$Exclude,
    [switch]$SimpleMatch,
    [switch]$CaseSensitive,
    [ValidateRange(0, 20)][int]$Context = 0,
    [int]$MaxFileSizeMB = 50
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}

# Extensions that are almost always binary and never worth scanning.
$binaryExtensions = @(
    '.exe', '.dll', '.sys', '.pdb', '.zip', '.7z', '.rar', '.gz', '.iso', '.msi', '.cab'
    '.jpg', '.jpeg', '.png', '.gif', '.bmp', '.ico', '.mp3', '.mp4', '.avi', '.mkv'
    '.pdf', '.docx', '.xlsx', '.pptx', '.bin', '.dat', '.vhd', '.vhdx'
)

$maxBytes = $MaxFileSizeMB * 1MB

$files = Get-ChildItem -LiteralPath $Path -File -Recurse -Force -Include $Include -Exclude $Exclude -ErrorAction SilentlyContinue |
    Where-Object { $_.Length -le $maxBytes -and $binaryExtensions -notcontains $_.Extension.ToLower() }

Write-Verbose "Searching $($files.Count) file(s)..."

$selectArgs = @{
    Pattern     = $Pattern
    ErrorAction = 'SilentlyContinue'
}
if ($SimpleMatch)   { $selectArgs.SimpleMatch = $true }
if ($CaseSensitive) { $selectArgs.CaseSensitive = $true }
if ($Context -gt 0) { $selectArgs.Context = $Context }

$scanned = 0
foreach ($file in $files) {
    $scanned++
    Write-Progress -Activity 'Searching' -Status $file.Name `
        -PercentComplete (($scanned / [math]::Max($files.Count, 1)) * 100)

    Select-String -LiteralPath $file.FullName @selectArgs | ForEach-Object {
        [pscustomobject]@{
            FileName   = $file.Name
            LineNumber = $_.LineNumber
            Match      = $_.Matches[0].Value
            Line       = $_.Line.Trim()
            Before     = if ($Context) { ($_.Context.PreContext  -join ' | ') } else { $null }
            After      = if ($Context) { ($_.Context.PostContext -join ' | ') } else { $null }
            Directory  = $file.DirectoryName
            FullName   = $file.FullName
        }
    }
}
Write-Progress -Activity 'Searching' -Completed
