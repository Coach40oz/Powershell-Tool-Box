<#
.SYNOPSIS
    Interactive menu for browsing and running the scripts in this toolbox.

.DESCRIPTION
    Discovers every script in the Scripts folder, reads its comment-based help, and presents
    a searchable menu. Shows each script's synopsis and parameters before running it, so you
    are not guessing at what a script does or what it needs.

.PARAMETER ScriptRoot
    Root folder containing the numbered category folders. Defaults to the Scripts folder
    that contains this script.

.PARAMETER Search
    Jump straight to results matching this term.

.PARAMETER ListOnly
    Print the full index and exit, without the interactive menu.

.EXAMPLE
    .\Show-ToolBoxMenu.ps1

.EXAMPLE
    .\Show-ToolBoxMenu.ps1 -Search disk

.EXAMPLE
    .\Show-ToolBoxMenu.ps1 -ListOnly | Export-Csv .\script-index.csv -NoTypeInformation

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [string]$ScriptRoot,
    [string]$Search,
    [switch]$ListOnly
)

if (-not $ScriptRoot) {
    # This script lives in Scripts\10-Utilities, so the root is one level up.
    $ScriptRoot = Split-Path -Path $PSScriptRoot -Parent
}

if (-not (Test-Path -LiteralPath $ScriptRoot)) {
    throw "Script root not found: $ScriptRoot. Specify -ScriptRoot."
}

# --- Build the index -----------------------------------------------------------
Write-Verbose "Indexing scripts under $ScriptRoot..."

$index = [System.Collections.Generic.List[object]]::new()
$number = 0

foreach ($categoryFolder in (Get-ChildItem -LiteralPath $ScriptRoot -Directory | Sort-Object Name)) {
    $categoryName = $categoryFolder.Name -replace '^\d+-', '' -creplace '([a-z])([A-Z])', '$1 $2'

    foreach ($file in (Get-ChildItem -LiteralPath $categoryFolder.FullName -Filter '*.ps1' | Sort-Object Name)) {
        $number++

        $synopsis = $null
        $notes    = $null
        try {
            $help = Get-Help -Name $file.FullName -ErrorAction Stop
            $synopsis = ($help.Synopsis -replace '\s+', ' ').Trim()
            $notes    = ($help.alertSet.alert.Text -replace '\s+', ' ').Trim()
        }
        catch {
            # Fall back to reading the .SYNOPSIS line directly.
            $content = Get-Content -LiteralPath $file.FullName -TotalCount 12 -ErrorAction SilentlyContinue
            $synopsisIndex = ($content | Select-String -Pattern '^\s*\.SYNOPSIS' | Select-Object -First 1).LineNumber
            if ($synopsisIndex) { $synopsis = $content[$synopsisIndex].Trim() }
        }

        $requiresElevation = (Select-String -LiteralPath $file.FullName -Pattern 'elevated|Requires elevation' -Quiet -ErrorAction SilentlyContinue)
        $requiresAd        = (Select-String -LiteralPath $file.FullName -Pattern 'ActiveDirectory module' -Quiet -ErrorAction SilentlyContinue)
        $isDestructive     = (Select-String -LiteralPath $file.FullName -Pattern "ConfirmImpact\s*=\s*'High'" -Quiet -ErrorAction SilentlyContinue)

        $index.Add([pscustomobject]@{
            Number        = $number
            Category      = $categoryName
            Name          = $file.BaseName
            Synopsis      = $synopsis
            Elevation     = [bool]$requiresElevation
            RequiresAD    = [bool]$requiresAd
            Destructive   = [bool]$isDestructive
            Path          = $file.FullName
            Notes         = $notes
        })
    }
}

if ($index.Count -eq 0) {
    throw "No .ps1 files found under $ScriptRoot."
}

if ($ListOnly) {
    return $index
}

# --- Interactive menu ----------------------------------------------------------
function Show-Index {
    param([object[]]$Items, [string]$Heading)

    Write-Host ''
    Write-Host "  $Heading" -ForegroundColor Cyan
    Write-Host ('  ' + ('-' * 76)) -ForegroundColor DarkGray

    $currentCategory = $null
    foreach ($item in $Items) {
        if ($item.Category -ne $currentCategory) {
            $currentCategory = $item.Category
            Write-Host ''
            Write-Host "  $currentCategory" -ForegroundColor Yellow
        }

        $flags = @()
        if ($item.Elevation)   { $flags += 'admin' }
        if ($item.RequiresAD)  { $flags += 'AD' }
        if ($item.Destructive) { $flags += 'changes state' }
        $flagText = if ($flags) { " [$($flags -join ', ')]" } else { '' }

        Write-Host ('   {0,3}. ' -f $item.Number) -NoNewline -ForegroundColor DarkGray
        Write-Host $item.Name -NoNewline -ForegroundColor White
        Write-Host $flagText -ForegroundColor DarkYellow

        if ($item.Synopsis) {
            $short = if ($item.Synopsis.Length -gt 70) { $item.Synopsis.Substring(0, 67) + '...' } else { $item.Synopsis }
            Write-Host "        $short" -ForegroundColor DarkGray
        }
    }
}

function Show-ScriptDetail {
    param($Item)

    Clear-Host
    Write-Host ''
    Write-Host "  $($Item.Name)" -ForegroundColor Cyan
    Write-Host ('  ' + ('=' * 76)) -ForegroundColor DarkGray
    Write-Host "  Category : $($Item.Category)"
    Write-Host "  Path     : $($Item.Path)" -ForegroundColor DarkGray
    Write-Host ''

    try {
        $help = Get-Help -Name $Item.Path -Full -ErrorAction Stop

        Write-Host '  SYNOPSIS' -ForegroundColor Yellow
        Write-Host "    $($help.Synopsis.Trim())"
        Write-Host ''

        if ($help.Description) {
            Write-Host '  DESCRIPTION' -ForegroundColor Yellow
            ($help.Description.Text -split "`n") | ForEach-Object { Write-Host "    $($_.Trim())" }
            Write-Host ''
        }

        if ($help.Parameters.Parameter) {
            Write-Host '  PARAMETERS' -ForegroundColor Yellow
            foreach ($parameter in $help.Parameters.Parameter) {
                $required = if ($parameter.Required -eq 'true') { ' (required)' } else { '' }
                Write-Host "    -$($parameter.Name)$required" -ForegroundColor White
                if ($parameter.Description) {
                    $text = ($parameter.Description.Text -replace '\s+', ' ').Trim()
                    Write-Host "        $text" -ForegroundColor DarkGray
                }
            }
            Write-Host ''
        }

        if ($help.Examples.Example) {
            Write-Host '  EXAMPLES' -ForegroundColor Yellow
            foreach ($example in ($help.Examples.Example | Select-Object -First 3)) {
                Write-Host "    $($example.Code.Trim())" -ForegroundColor Green
            }
            Write-Host ''
        }
    }
    catch {
        Write-Host "  (Could not parse help: $($_.Exception.Message))" -ForegroundColor Red
    }

    if ($Item.Destructive) {
        Write-Host '  This script changes system state. Run it with -WhatIf first.' -ForegroundColor Yellow
        Write-Host ''
    }
}

$filtered = if ($Search) {
    $index | Where-Object { $_.Name -like "*$Search*" -or $_.Synopsis -like "*$Search*" -or $_.Category -like "*$Search*" }
} else { $index }

if ($Search -and -not $filtered) {
    Write-Warning "Nothing matched '$Search'. Showing everything."
    $filtered = $index
}

$running = $true
while ($running) {
    Clear-Host
    Write-Host ''
    Write-Host '  ================================================================' -ForegroundColor Cyan
    Write-Host '                      P O W E R S H E L L   T O O L   B O X       ' -ForegroundColor Cyan
    Write-Host '  ================================================================' -ForegroundColor Cyan
    Write-Host "   $($index.Count) scripts across $(($index.Category | Sort-Object -Unique).Count) categories" -ForegroundColor DarkGray

    $heading = if ($Search) { "Filtered by '$Search' ($($filtered.Count) result(s))" } else { 'All scripts' }
    Show-Index -Items $filtered -Heading $heading

    Write-Host ''
    Write-Host ('  ' + ('-' * 76)) -ForegroundColor DarkGray
    Write-Host '   Enter a number to view details, /text to search, * to clear, Q to quit' -ForegroundColor DarkGray
    Write-Host ''
    $choice = Read-Host '  Choice'

    switch -Regex ($choice) {
        '^[Qq]$' { $running = $false }

        '^\*$' {
            $Search = $null
            $filtered = $index
        }

        '^/(.+)$' {
            $Search = $Matches[1].Trim()
            $filtered = $index | Where-Object {
                $_.Name -like "*$Search*" -or $_.Synopsis -like "*$Search*" -or $_.Category -like "*$Search*"
            }
            if (-not $filtered) {
                Write-Host "  Nothing matched '$Search'." -ForegroundColor Yellow
                Start-Sleep -Seconds 2
                $Search = $null
                $filtered = $index
            }
        }

        '^\d+$' {
            $selected = $index | Where-Object Number -eq ([int]$choice) | Select-Object -First 1
            if (-not $selected) {
                Write-Host '  No script with that number.' -ForegroundColor Red
                Start-Sleep -Seconds 2
                break
            }

            Show-ScriptDetail -Item $selected

            Write-Host '  [R] Run   [W] Run with -WhatIf   [E] Open in editor   [Enter] Back' -ForegroundColor DarkGray
            $action = Read-Host '  Action'

            switch -Regex ($action) {
                '^[Rr]$' {
                    Write-Host ''
                    Write-Host "  Running $($selected.Name)..." -ForegroundColor Green
                    Write-Host '  (Add parameters at the prompt below, or press Enter for defaults.)' -ForegroundColor DarkGray
                    $parameters = Read-Host '  Parameters'
                    Write-Host ''
                    try {
                        if ($parameters) {
                            Invoke-Expression "& '$($selected.Path)' $parameters"
                        }
                        else {
                            & $selected.Path
                        }
                    }
                    catch {
                        Write-Host "  Script error: $($_.Exception.Message)" -ForegroundColor Red
                    }
                    Write-Host ''
                    Read-Host '  Press Enter to continue'
                }
                '^[Ww]$' {
                    Write-Host ''
                    try { & $selected.Path -WhatIf }
                    catch { Write-Host "  Script error: $($_.Exception.Message)" -ForegroundColor Red }
                    Write-Host ''
                    Read-Host '  Press Enter to continue'
                }
                '^[Ee]$' {
                    try { Invoke-Item -LiteralPath $selected.Path }
                    catch { Write-Host "  Could not open the file: $($_.Exception.Message)" -ForegroundColor Red }
                }
            }
        }
    }
}

Write-Host ''
Write-Host '  Goodbye.' -ForegroundColor Cyan
