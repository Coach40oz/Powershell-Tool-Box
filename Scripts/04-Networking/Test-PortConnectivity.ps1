<#
.SYNOPSIS
    Tests TCP connectivity to a set of hosts and ports, in parallel.

.DESCRIPTION
    Firewall-rule verification for admins: give it the hosts and ports an application needs
    and it tells you which paths are open, closed or filtered, with connection latency.
    Includes named service shortcuts so you do not have to remember port numbers.

.PARAMETER ComputerName
    Hosts to test.

.PARAMETER Port
    Ports to test on each host.

.PARAMETER Service
    Named service shortcuts to expand into ports: HTTP, HTTPS, RDP, SMB, SSH, DNS, LDAP,
    LDAPS, SQL, SMTP, WinRM, WinRMS.

.PARAMETER TimeoutMilliseconds
    Connection timeout. Default 2000.

.PARAMETER ThrottleLimit
    Maximum concurrent tests. Default 32.

.EXAMPLE
    .\Test-PortConnectivity.ps1 -ComputerName dc01 -Service LDAP,LDAPS,SMB

.EXAMPLE
    .\Test-PortConnectivity.ps1 -ComputerName web01,web02 -Port 80,443,8080 | Where-Object { -not $_.Open }

.NOTES
    Part of the PowerShell Tool Box. Scoped to hosts you are authorised to test.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, ValueFromPipeline)][string[]]$ComputerName,
    [int[]]$Port,
    [ValidateSet('HTTP','HTTPS','RDP','SMB','SSH','DNS','LDAP','LDAPS','SQL','SMTP','WinRM','WinRMS')]
    [string[]]$Service,
    [ValidateRange(100, 60000)][int]$TimeoutMilliseconds = 2000,
    [ValidateRange(1, 128)][int]$ThrottleLimit = 32
)

begin {
    $serviceMap = @{
        HTTP = 80; HTTPS = 443; RDP = 3389; SMB = 445; SSH = 22; DNS = 53
        LDAP = 389; LDAPS = 636; SQL = 1433; SMTP = 25; WinRM = 5985; WinRMS = 5986
    }
    $allHosts = [System.Collections.Generic.List[string]]::new()
}

process {
    foreach ($c in $ComputerName) { $allHosts.Add($c) }
}

end {
    $portList = [System.Collections.Generic.List[int]]::new()
    foreach ($p in $Port) { $portList.Add($p) }
    foreach ($s in $Service) { $portList.Add($serviceMap[$s]) }

    if ($portList.Count -eq 0) {
        throw 'Specify at least one -Port or -Service.'
    }

    $jobs = foreach ($target in $allHosts) {
        foreach ($p in ($portList | Sort-Object -Unique)) {
            [pscustomobject]@{ ComputerName = $target; Port = $p }
        }
    }

    $test = {
        param($Target, $TcpPort, $Timeout, $Map)

        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        $client = [System.Net.Sockets.TcpClient]::new()
        $open   = $false
        $errorText = $null
        try {
            $async = $client.BeginConnect($Target, $TcpPort, $null, $null)
            if ($async.AsyncWaitHandle.WaitOne($Timeout, $false)) {
                $client.EndConnect($async)
                $open = $client.Connected
            }
            else { $errorText = 'Timed out (filtered or host down)' }
        }
        catch { $errorText = $_.Exception.Message }
        finally { $client.Close(); $stopwatch.Stop() }

        [pscustomobject]@{
            ComputerName = $Target
            Port         = $TcpPort
            Service      = ($Map.GetEnumerator() | Where-Object Value -eq $TcpPort | Select-Object -First 1).Key
            Open         = $open
            LatencyMs    = [math]::Round($stopwatch.Elapsed.TotalMilliseconds, 1)
            Detail       = if ($open) { 'Connection succeeded' }
                           elseif ($errorText) { $errorText }
                           else { 'Connection refused' }
            TestedOn     = Get-Date
        }
    }

    if ($PSVersionTable.PSVersion.Major -ge 7) {
        # A $using: expression cannot contain a method call, so stringify the scriptblock first.
        $testText = $test.ToString()

        $jobs | ForEach-Object -ThrottleLimit $ThrottleLimit -Parallel {
            $sb = [scriptblock]::Create($using:testText)
            & $sb $_.ComputerName $_.Port $using:TimeoutMilliseconds $using:serviceMap
        }
    }
    else {
        # Windows PowerShell 5.1 has no -Parallel; run sequentially.
        foreach ($job in $jobs) {
            & $test $job.ComputerName $job.Port $TimeoutMilliseconds $serviceMap
        }
    }
}
