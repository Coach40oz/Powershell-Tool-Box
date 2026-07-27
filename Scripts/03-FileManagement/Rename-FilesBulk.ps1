<#
.SYNOPSIS
    Renames files in bulk using find/replace, sequential numbering or date stamps.

.DESCRIPTION
    Handles the three renaming jobs that come up constantly: substituting text in names,
    numbering a sequence with a prefix, and prefixing or suffixing the file's date. Detects
    name collisions before renaming anything and supports -WhatIf.

.PARAMETER Path
    Folder containing the files. Defaults to the current directory.

.PARAMETER Filter
    File filter. Default '*'.

.PARAMETER Mode
    Replace, Sequence or DateStamp.

.PARAMETER Find
    Text or regex to find (Replace mode).

.PARAMETER ReplaceWith
    Replacement text (Replace mode). Defaults to an empty string.

.PARAMETER UseRegex
    Treat -Find as a regular expression.

.PARAMETER BaseName
    Base name for Sequence mode, e.g. 'Invoice' produces Invoice_001.pdf.

.PARAMETER StartAt
    Starting number for Sequence mode. Default 1.

.PARAMETER Digits
    Zero-padding width for Sequence mode. Default 3.

.PARAMETER DateFormat
    Date format string (standard .NET format specifiers) for DateStamp mode.
    Default 'yyyy-MM-dd'.

.PARAMETER Position
    Prefix or Suffix for DateStamp mode. Default Prefix.

.PARAMETER Recurse
    Include subfolders.

.EXAMPLE
    .\Rename-FilesBulk.ps1 -Path .\photos -Mode DateStamp -Filter *.jpg -WhatIf

.EXAMPLE
    .\Rename-FilesBulk.ps1 -Mode Replace -Find ' ' -ReplaceWith '_' -Filter *.txt

.EXAMPLE
    .\Rename-FilesBulk.ps1 -Mode Sequence -BaseName Scan -Filter *.pdf -Digits 4

.NOTES
    Part of the PowerShell Tool Box. Always preview with -WhatIf on a folder that matters.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Path = (Get-Location).Path,
    [string]$Filter = '*',
    [Parameter(Mandatory)][ValidateSet('Replace', 'Sequence', 'DateStamp')][string]$Mode,
    [string]$Find,
    [string]$ReplaceWith = '',
    [switch]$UseRegex,
    [string]$BaseName = 'File',
    [int]$StartAt = 1,
    [ValidateRange(1, 10)][int]$Digits = 3,
    [string]$DateFormat = 'yyyy-MM-dd',
    [ValidateSet('Prefix', 'Suffix')][string]$Position = 'Prefix',
    [switch]$Recurse
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}
if ($Mode -eq 'Replace' -and -not $Find) {
    throw "-Find is required in Replace mode."
}

$files = Get-ChildItem -LiteralPath $Path -File -Filter $Filter -Recurse:$Recurse -ErrorAction SilentlyContinue |
    Sort-Object Name

if (-not $files) {
    Write-Warning "No files matched '$Filter' in $Path."
    return
}

# --- Build the rename plan -----------------------------------------------------
$plan    = [System.Collections.Generic.List[object]]::new()
$counter = $StartAt

foreach ($file in $files) {
    $newName = switch ($Mode) {
        'Replace' {
            if ($UseRegex) { $file.Name -replace $Find, $ReplaceWith }
            else           { $file.Name.Replace($Find, $ReplaceWith) }
        }
        'Sequence' {
            '{0}_{1}{2}' -f $BaseName, $counter.ToString().PadLeft($Digits, '0'), $file.Extension
        }
        'DateStamp' {
            $stamp = $file.LastWriteTime.ToString($DateFormat)
            if ($Position -eq 'Prefix') { '{0}_{1}' -f $stamp, $file.Name }
            else { '{0}_{1}{2}' -f $file.BaseName, $stamp, $file.Extension }
        }
    }
    $counter++

    $plan.Add([pscustomobject]@{
        Directory = $file.DirectoryName
        OldName   = $file.Name
        NewName   = $newName
        FullName  = $file.FullName
        Changed   = ($newName -ne $file.Name)
    })
}

# --- Collision check -----------------------------------------------------------
$collisions = $plan | Where-Object Changed |
    Group-Object { "$($_.Directory)|$($_.NewName)" } |
    Where-Object Count -gt 1

if ($collisions) {
    foreach ($c in $collisions) {
        Write-Warning "Name collision: $($c.Count) files would become '$(($c.Group)[0].NewName)'."
    }
    throw "Aborting: the rename plan produces $($collisions.Count) collision(s). Adjust your parameters."
}

# --- Execute -------------------------------------------------------------------
foreach ($item in $plan) {
    $status = 'Skipped (no change)'

    if ($item.Changed) {
        $target = Join-Path $item.Directory $item.NewName
        if (Test-Path -LiteralPath $target) {
            $status = 'Skipped (target exists)'
        }
        elseif ($PSCmdlet.ShouldProcess($item.FullName, "Rename to '$($item.NewName)'")) {
            try {
                Rename-Item -LiteralPath $item.FullName -NewName $item.NewName -ErrorAction Stop
                $status = 'Renamed'
            }
            catch {
                Write-Warning "Rename failed for '$($item.OldName)': $($_.Exception.Message)"
                $status = 'Failed'
            }
        }
        else { $status = 'WhatIf' }
    }

    [pscustomobject]@{
        OldName   = $item.OldName
        NewName   = $item.NewName
        Status    = $status
        Directory = $item.Directory
    }
}
