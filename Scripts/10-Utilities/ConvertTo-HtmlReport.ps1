<#
.SYNOPSIS
    Converts pipeline objects into a styled, self-contained HTML report.

.DESCRIPTION
    Turns any script's output into a presentable page: sortable-looking table, conditional
    row highlighting driven by rules you supply, a summary header, and no external
    dependencies so it renders from a file share or an email attachment.

.PARAMETER InputObject
    Objects to render. Accepts pipeline input.

.PARAMETER Path
    Output HTML file. Defaults to a timestamped file in the current folder.

.PARAMETER Title
    Report title.

.PARAMETER Description
    Paragraph shown under the title.

.PARAMETER HighlightRule
    Hashtable of column name to a scriptblock returning a colour name, e.g.
    @{ Status = { param($v) if ($v -eq 'Critical') { 'red' } elseif ($v -eq 'Warning') { 'orange' } } }

.PARAMETER GroupBy
    Property to group rows by, producing one table per group.

.PARAMETER Show
    Open the report when finished.

.EXAMPLE
    .\Get-DiskSpaceReport.ps1 | .\ConvertTo-HtmlReport.ps1 -Title 'Disk Space' -Show

.EXAMPLE
    .\Get-DiskSpaceReport.ps1 | .\ConvertTo-HtmlReport.ps1 -Title 'Disk Space' `
        -HighlightRule @{ Status = { param($v) if ($v -eq 'Critical') { 'red' } elseif ($v -eq 'Warning') { 'orange' } } }

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]$InputObject,
    [string]$Path,
    [string]$Title = 'PowerShell Report',
    [string]$Description,
    [hashtable]$HighlightRule,
    [string]$GroupBy,
    [switch]$Show
)

begin {
    $items = [System.Collections.Generic.List[object]]::new()
}

process {
    foreach ($item in $InputObject) { $items.Add($item) }
}

end {
    if ($items.Count -eq 0) {
        Write-Warning 'No input objects; nothing to render.'
        return
    }

    if (-not $Path) {
        $safeTitle = ($Title -replace '[^\w\-]', '-')
        $Path = Join-Path (Get-Location) ("{0}-{1}.html" -f $safeTitle, (Get-Date -Format 'yyyyMMdd-HHmm'))
    }

    function ConvertTo-Table {
        param([object[]]$Rows)

        $columns = $Rows[0].PSObject.Properties.Name

        $sb = [System.Text.StringBuilder]::new()
        [void]$sb.AppendLine('<table>')
        [void]$sb.AppendLine('<thead><tr>')
        foreach ($column in $columns) {
            [void]$sb.AppendLine("<th>$([System.Net.WebUtility]::HtmlEncode($column))</th>")
        }
        [void]$sb.AppendLine('</tr></thead><tbody>')

        foreach ($row in $Rows) {
            [void]$sb.AppendLine('<tr>')
            foreach ($column in $columns) {
                $value = $row.$column
                $text  = if ($null -eq $value) { '' } else { [System.Net.WebUtility]::HtmlEncode([string]$value) }

                $colour = $null
                if ($HighlightRule -and $HighlightRule.ContainsKey($column)) {
                    try { $colour = & $HighlightRule[$column] $value } catch { $colour = $null }
                }

                $cellStyle = if ($colour) { " style=`"background:$colour;color:#fff;font-weight:600`"" } else { '' }
                [void]$sb.AppendLine("<td$cellStyle>$text</td>")
            }
            [void]$sb.AppendLine('</tr>')
        }

        [void]$sb.AppendLine('</tbody></table>')
        $sb.ToString()
    }

    $style = @'
<style>
 * { box-sizing: border-box; }
 body { font-family: Segoe UI, Arial, sans-serif; margin: 0; padding: 28px; background: #f4f6f8; color: #222; }
 .card { background: #fff; border-radius: 6px; padding: 24px; box-shadow: 0 1px 4px rgba(0,0,0,.12); max-width: 1400px; margin: 0 auto; }
 h1 { color: #0b5394; margin: 0 0 6px; font-size: 26px; }
 h2 { color: #0b5394; font-size: 18px; margin-top: 28px; border-bottom: 2px solid #e1e6eb; padding-bottom: 6px; }
 .desc { color: #555; margin: 0 0 18px; }
 .stats { display: flex; gap: 16px; flex-wrap: wrap; margin: 18px 0; }
 .stat { background: #eef3f9; border-left: 4px solid #0b5394; padding: 10px 16px; border-radius: 3px; }
 .stat .n { font-size: 22px; font-weight: 700; color: #0b5394; display: block; }
 .stat .l { font-size: 12px; color: #666; text-transform: uppercase; letter-spacing: .04em; }
 .wrap { overflow-x: auto; }
 table { border-collapse: collapse; width: 100%; font-size: 13px; margin-top: 10px; }
 th { background: #0b5394; color: #fff; text-align: left; padding: 9px 12px; position: sticky; top: 0; white-space: nowrap; }
 td { border-bottom: 1px solid #e6eaee; padding: 7px 12px; vertical-align: top; }
 tbody tr:nth-child(even) td { background: #fafbfc; }
 tbody tr:hover td { background: #eef3f9; }
 .footer { margin-top: 26px; padding-top: 14px; border-top: 1px solid #e1e6eb; font-size: 12px; color: #888; }
</style>
'@

    $parts = [System.Collections.Generic.List[string]]::new()
    $parts.Add('<div class="card">')
    $parts.Add("<h1>$([System.Net.WebUtility]::HtmlEncode($Title))</h1>")
    if ($Description) {
        $parts.Add("<p class='desc'>$([System.Net.WebUtility]::HtmlEncode($Description))</p>")
    }

    $parts.Add('<div class="stats">')
    $parts.Add("<div class='stat'><span class='n'>$($items.Count)</span><span class='l'>Rows</span></div>")
    $parts.Add("<div class='stat'><span class='n'>$($items[0].PSObject.Properties.Name.Count)</span><span class='l'>Columns</span></div>")
    if ($GroupBy) {
        $groupCount = ($items | Group-Object -Property $GroupBy).Count
        $parts.Add("<div class='stat'><span class='n'>$groupCount</span><span class='l'>$GroupBy groups</span></div>")
    }
    $parts.Add("<div class='stat'><span class='n'>$(Get-Date -Format 'HH:mm')</span><span class='l'>$(Get-Date -Format 'dd MMM yyyy')</span></div>")
    $parts.Add('</div>')

    if ($GroupBy) {
        foreach ($group in ($items | Group-Object -Property $GroupBy | Sort-Object Name)) {
            $parts.Add("<h2>$([System.Net.WebUtility]::HtmlEncode([string]$group.Name)) <small>($($group.Count))</small></h2>")
            $parts.Add('<div class="wrap">')
            $parts.Add((ConvertTo-Table -Rows $group.Group))
            $parts.Add('</div>')
        }
    }
    else {
        $parts.Add('<div class="wrap">')
        $parts.Add((ConvertTo-Table -Rows $items.ToArray()))
        $parts.Add('</div>')
    }

    $parts.Add("<div class='footer'>Generated $(Get-Date -Format 'dddd, dd MMMM yyyy HH:mm') on $env:COMPUTERNAME by $env:USERNAME &mdash; PowerShell Tool Box</div>")
    $parts.Add('</div>')

    $html = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$([System.Net.WebUtility]::HtmlEncode($Title))</title>
$style
</head>
<body>
$($parts -join "`n")
</body>
</html>
"@

    $html | Out-File -FilePath $Path -Encoding utf8
    Write-Host "Report written to: $Path" -ForegroundColor Green

    if ($Show) { Invoke-Item -Path $Path }

    Get-Item -LiteralPath $Path
}
