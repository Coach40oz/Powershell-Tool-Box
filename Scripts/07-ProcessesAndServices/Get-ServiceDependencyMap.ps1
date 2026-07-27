<#
.SYNOPSIS
    Maps what a service depends on and what depends on it.

.DESCRIPTION
    Before stopping a service in production you want to know the blast radius. This script
    walks both directions of the dependency tree and shows the full chain, plus the order in
    which services would need to be stopped and started.

.PARAMETER Name
    Service to map. Accepts wildcards.

.PARAMETER ComputerName
    Computer to query. Defaults to the local machine.

.PARAMETER Direction
    DependsOn (what this service needs), RequiredBy (what needs this service), or Both.
    Default Both.

.PARAMETER MaxDepth
    Maximum recursion depth. Default 5.

.EXAMPLE
    .\Get-ServiceDependencyMap.ps1 -Name LanmanServer

.EXAMPLE
    .\Get-ServiceDependencyMap.ps1 -Name MSSQLSERVER -Direction RequiredBy

.NOTES
    Part of the PowerShell Tool Box.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)][string]$Name,
    [string]$ComputerName = $env:COMPUTERNAME,
    [ValidateSet('DependsOn', 'RequiredBy', 'Both')][string]$Direction = 'Both',
    [ValidateRange(1, 10)][int]$MaxDepth = 5
)

$getArgs = @{ ErrorAction = 'Stop' }
if ($ComputerName -ne $env:COMPUTERNAME -and $ComputerName -ne 'localhost') {
    $getArgs.ComputerName = $ComputerName
}

try {
    $roots = Get-Service -Name $Name @getArgs
}
catch {
    throw "[$ComputerName] Service '$Name' not found: $($_.Exception.Message)"
}

function Expand-DependencyTree {
    param(
        $Service,
        [string]$RootName,
        [string]$Which,
        [int]$Depth,
        [System.Collections.Generic.HashSet[string]]$Visited
    )

    if ($Depth -gt $MaxDepth) { return }

    $children = if ($Which -eq 'DependsOn') { $Service.ServicesDependedOn } else { $Service.DependentServices }

    foreach ($child in $children) {
        $key = "$Which|$($child.Name)"
        if (-not $Visited.Add($key)) { continue }

        # StartType is unavailable on some service objects; resolve it before building the row.
        $childStartType = try { $child.StartType } catch { $null }

        [pscustomobject]@{
            ComputerName = $ComputerName
            RootService  = $RootName
            Relationship = if ($Which -eq 'DependsOn') { 'Depends on' } else { 'Required by' }
            Depth        = $Depth
            Indent       = ('  ' * $Depth) + $child.DisplayName
            Name         = $child.Name
            DisplayName  = $child.DisplayName
            Status       = $child.Status
            StartType    = $childStartType
            Impact       = if ($Which -eq 'RequiredBy' -and $child.Status -eq 'Running') {
                                'Will stop if the root service is stopped'
                           } elseif ($Which -eq 'DependsOn' -and $child.Status -ne 'Running') {
                                'Not running - the root service may fail to start'
                           } else { $null }
        }

        Expand-DependencyTree -Service $child -RootName $RootName -Which $Which -Depth ($Depth + 1) -Visited $Visited
    }
}

foreach ($root in $roots) {
    $rootStartType = try { $root.StartType } catch { $null }

    [pscustomobject]@{
        ComputerName = $ComputerName
        RootService  = $root.Name
        Relationship = 'Root'
        Depth        = 0
        Indent       = $root.DisplayName
        Name         = $root.Name
        DisplayName  = $root.DisplayName
        Status       = $root.Status
        StartType    = $rootStartType
        Impact       = $null
    }

    if ($Direction -in 'DependsOn', 'Both') {
        $visited = [System.Collections.Generic.HashSet[string]]::new()
        Expand-DependencyTree -Service $root -RootName $root.Name -Which 'DependsOn' -Depth 1 -Visited $visited
    }

    if ($Direction -in 'RequiredBy', 'Both') {
        $visited = [System.Collections.Generic.HashSet[string]]::new()
        Expand-DependencyTree -Service $root -RootName $root.Name -Which 'RequiredBy' -Depth 1 -Visited $visited
    }

    # --- Suggested stop/start order ---
    $dependents = @($root.DependentServices | Where-Object Status -eq 'Running')
    if ($dependents) {
        Write-Host "`nTo stop '$($root.Name)' safely, stop these first (in order):" -ForegroundColor Yellow
        $dependents | ForEach-Object { Write-Host "  - $($_.DisplayName) ($($_.Name))" }
        Write-Host "Then start them again in reverse order after '$($root.Name)' is back up." -ForegroundColor Yellow
    }
}
