<#
.SYNOPSIS
    Finds certificates nearing expiry in local stores and on remote HTTPS endpoints.

.DESCRIPTION
    Expired certificates cause outages that are entirely preventable. This script reports on
    two sources: the certificate stores of a machine, and the certificates actually presented
    by a list of HTTPS endpoints, which is what your users experience.

.PARAMETER ComputerName
    Computers whose certificate stores to inspect. Defaults to the local machine.

.PARAMETER StoreLocation
    LocalMachine or CurrentUser. Default LocalMachine.

.PARAMETER DaysUntilExpiry
    Report certificates expiring within this many days. Default 60. Use 0 for all.

.PARAMETER Url
    HTTPS endpoints to check the live certificate of, e.g. 'https://www.contoso.com'.

.PARAMETER IncludeExpired
    Include certificates that have already expired.

.EXAMPLE
    .\Get-CertificateExpiryReport.ps1 -DaysUntilExpiry 30

.EXAMPLE
    .\Get-CertificateExpiryReport.ps1 -Url https://www.contoso.com,https://portal.contoso.com

.NOTES
    Part of the PowerShell Tool Box. Store inspection needs elevation for LocalMachine.
#>
[CmdletBinding()]
param(
    [string[]]$ComputerName = $env:COMPUTERNAME,
    [ValidateSet('LocalMachine', 'CurrentUser')][string]$StoreLocation = 'LocalMachine',
    [ValidateRange(0, 3650)][int]$DaysUntilExpiry = 60,
    [string[]]$Url,
    [switch]$IncludeExpired
)

# --- Certificate stores --------------------------------------------------------
$storeScript = {
    param($Location, $Days, $ShowExpired)

    Get-ChildItem -Path "Cert:\$Location" -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.PSIsContainer -eq $false -and $_.NotAfter } |
        ForEach-Object {
            $daysLeft = [math]::Round(($_.NotAfter - (Get-Date)).TotalDays, 1)

            if (-not $ShowExpired -and $daysLeft -lt 0) { return }
            if ($Days -gt 0 -and $daysLeft -gt $Days)   { return }

            # try/catch is a statement, so resolve the key size before building the object.
            $keySize = try { $_.PublicKey.Key.KeySize } catch { $null }

            [pscustomobject]@{
                ComputerName = $env:COMPUTERNAME
                Source       = 'Store'
                Store        = ($_.PSParentPath -split '::')[-1]
                Subject      = $_.Subject
                Issuer       = $_.Issuer
                FriendlyName = $_.FriendlyName
                Thumbprint   = $_.Thumbprint
                NotBefore    = $_.NotBefore
                NotAfter     = $_.NotAfter
                DaysLeft     = $daysLeft
                HasPrivateKey= $_.HasPrivateKey
                SignatureAlgorithm = $_.SignatureAlgorithm.FriendlyName
                KeySize      = $keySize
                Status       = if ($daysLeft -lt 0)   { 'EXPIRED' }
                               elseif ($daysLeft -le 14) { 'Expiring imminently' }
                               elseif ($daysLeft -le 30) { 'Expiring soon' }
                               else { 'OK' }
            }
        }
}

foreach ($computer in $ComputerName) {
    try {
        if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
            & $storeScript $StoreLocation $DaysUntilExpiry $IncludeExpired.IsPresent
        }
        else {
            Invoke-Command -ComputerName $computer -ScriptBlock $storeScript `
                -ArgumentList $StoreLocation, $DaysUntilExpiry, $IncludeExpired.IsPresent -ErrorAction Stop
        }
    }
    catch {
        Write-Warning "[$computer] Certificate store query failed: $($_.Exception.Message)"
    }
}

# --- Live HTTPS endpoints ------------------------------------------------------
foreach ($endpoint in $Url) {
    try {
        $uri  = [System.Uri]$endpoint
        $port = if ($uri.Port -gt 0) { $uri.Port } else { 443 }

        $tcpClient = [System.Net.Sockets.TcpClient]::new()
        $tcpClient.Connect($uri.Host, $port)

        # Accept any certificate so we can inspect even an invalid one.
        $sslStream = [System.Net.Security.SslStream]::new(
            $tcpClient.GetStream(), $false,
            { param($callbackSender, $certificate, $chain, $sslErrors) $true }
        )

        try {
            $sslStream.AuthenticateAsClient($uri.Host)
            $cert = [System.Security.Cryptography.X509Certificates.X509Certificate2]$sslStream.RemoteCertificate

            $daysLeft    = [math]::Round(($cert.NotAfter - (Get-Date)).TotalDays, 1)
            $certKeySize = try { $cert.PublicKey.Key.KeySize } catch { $null }

            [pscustomobject]@{
                ComputerName = $uri.Host
                Source       = 'HTTPS endpoint'
                Store        = $endpoint
                Subject      = $cert.Subject
                Issuer       = $cert.Issuer
                FriendlyName = $cert.FriendlyName
                Thumbprint   = $cert.Thumbprint
                NotBefore    = $cert.NotBefore
                NotAfter     = $cert.NotAfter
                DaysLeft     = $daysLeft
                HasPrivateKey= $false
                SignatureAlgorithm = $cert.SignatureAlgorithm.FriendlyName
                KeySize      = $certKeySize
                Status       = if ($daysLeft -lt 0)      { 'EXPIRED' }
                               elseif ($daysLeft -le 14) { 'Expiring imminently' }
                               elseif ($daysLeft -le 30) { 'Expiring soon' }
                               else { 'OK' }
            }
        }
        finally {
            $sslStream.Dispose()
            $tcpClient.Close()
        }
    }
    catch {
        Write-Warning "Could not retrieve the certificate for '$endpoint': $($_.Exception.Message)"
    }
}
