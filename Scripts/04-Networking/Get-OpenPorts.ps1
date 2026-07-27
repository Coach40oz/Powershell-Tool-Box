<#
.SYNOPSIS
    Lists listening ports and active connections with the owning process.

.DESCRIPTION
    The answer to "what is using port 8080?". Maps every TCP/UDP endpoint to its process
    name, path and owner, so you can identify unexpected listeners quickly.

.PARAMETER State
    Filter connections: Listen, Established or All. Default Listen.

.PARAMETER Port
    Only show these local port numbers.

.PARAMETER ProcessName
    Only show endpoints owned by processes matching this name (wildcards allowed).

.PARAMETER IncludeUdp
    Also include UDP endpoints.

.EXAMPLE
    .\Get-OpenPorts.ps1 -Port 80,443

.EXAMPLE
    .\Get-OpenPorts.ps1 -State Established | Group-Object ProcessName | Sort-Object Count -Descending

.NOTES
    Part of the PowerShell Tool Box. Run elevated to see process paths for system services.
#>
[CmdletBinding()]
param(
    [ValidateSet('Listen', 'Established', 'All')][string]$State = 'Listen',
    [int[]]$Port,
    [string]$ProcessName = '*',
    [switch]$IncludeUdp
)

# Cache process details once rather than per-connection.
$processCache = @{}
Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $processCache[$_.Id] = $_ }

$results = [System.Collections.Generic.List[object]]::new()

try {
    $tcp = Get-NetTCPConnection -ErrorAction Stop
}
catch {
    throw "Could not enumerate TCP connections: $($_.Exception.Message)"
}

if ($State -ne 'All') {
    $wanted = if ($State -eq 'Listen') { 'Listen' } else { 'Established' }
    $tcp = $tcp | Where-Object State -eq $wanted
}

foreach ($conn in $tcp) {
    $proc = $processCache[[int]$conn.OwningProcess]
    $results.Add([pscustomobject]@{
        Protocol      = 'TCP'
        LocalAddress  = $conn.LocalAddress
        LocalPort     = $conn.LocalPort
        RemoteAddress = $conn.RemoteAddress
        RemotePort    = $conn.RemotePort
        State         = $conn.State
        ProcessId     = $conn.OwningProcess
        ProcessName   = $proc.ProcessName
        ProcessPath   = $proc.Path
        StartTime     = $proc.StartTime
    })
}

if ($IncludeUdp) {
    foreach ($conn in (Get-NetUDPEndpoint -ErrorAction SilentlyContinue)) {
        $proc = $processCache[[int]$conn.OwningProcess]
        $results.Add([pscustomobject]@{
            Protocol      = 'UDP'
            LocalAddress  = $conn.LocalAddress
            LocalPort     = $conn.LocalPort
            RemoteAddress = $null
            RemotePort    = $null
            State         = 'Listening'
            ProcessId     = $conn.OwningProcess
            ProcessName   = $proc.ProcessName
            ProcessPath   = $proc.Path
            StartTime     = $proc.StartTime
        })
    }
}

$output = $results
if ($Port)       { $output = $output | Where-Object { $Port -contains $_.LocalPort } }
if ($ProcessName -ne '*') { $output = $output | Where-Object { $_.ProcessName -like $ProcessName } }

$output | Sort-Object Protocol, LocalPort
