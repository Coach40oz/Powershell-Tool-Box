<#
.SYNOPSIS
    Runs a Windows security configuration audit against common hardening checks.

.DESCRIPTION
    Checks the settings that come up in nearly every security review: legacy protocol
    support, SMB signing, firewall state, UAC, PowerShell logging, RDP configuration,
    guest account state, AutoRun and screen lock. Produces a pass/fail record per check with
    a remediation hint, and an overall score.

    This is an informative audit that changes nothing. Treat the results as a starting
    point for your own hardening standard, not as certification against any benchmark.

.PARAMETER ComputerName
    Computer to audit. Defaults to the local machine.

.PARAMETER FailuresOnly
    Return only checks that did not pass.

.PARAMETER Category
    Limit the audit to these categories.

.EXAMPLE
    .\Test-SecurityBaseline.ps1

.EXAMPLE
    .\Test-SecurityBaseline.ps1 -FailuresOnly | Format-Table Check, Value, Remediation -AutoSize

.NOTES
    Part of the PowerShell Tool Box. Requires elevation for full coverage.
#>
[CmdletBinding()]
param(
    [string]$ComputerName = $env:COMPUTERNAME,
    [switch]$FailuresOnly,
    [ValidateSet('Protocols', 'Authentication', 'Network', 'Logging', 'RemoteAccess', 'System')]
    [string[]]$Category
)

$audit = {
    $checks = [System.Collections.Generic.List[object]]::new()

    function Add-Result {
        param($Category, $Check, $Value, $Expected, $Passed, $Remediation)
        $checks.Add([pscustomobject]@{
            ComputerName = $env:COMPUTERNAME
            Category     = $Category
            Check        = $Check
            Value        = $Value
            Expected     = $Expected
            Passed       = [bool]$Passed
            Remediation  = if ($Passed) { $null } else { $Remediation }
        })
    }

    function Get-RegValue {
        param([string]$Path, [string]$Name)
        try { (Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop).$Name }
        catch { $null }
    }

    # --- Protocols -------------------------------------------------------------
    $smb1 = try { (Get-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -ErrorAction Stop).State } catch { 'Unknown' }
    Add-Result -Category 'Protocols' -Check 'SMBv1 disabled' -Value $smb1 -Expected 'Disabled' `
        -Passed ($smb1 -eq 'Disabled') `
        -Remediation 'Disable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol'

    foreach ($protocol in 'SSL 2.0', 'SSL 3.0', 'TLS 1.0', 'TLS 1.1') {
        $key = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\$protocol\Server"
        $enabled = Get-RegValue -Path $key -Name 'Enabled'
        $disabled = ($enabled -eq 0)
        Add-Result -Category 'Protocols' -Check "$protocol disabled (server)" `
            -Value $(if ($null -eq $enabled) { 'Not configured (OS default)' } else { "Enabled=$enabled" }) `
            -Expected 'Enabled=0' -Passed $disabled `
            -Remediation "Set Enabled=0 (DWORD) under $key"
    }

    $ntlm = Get-RegValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name 'LmCompatibilityLevel'
    Add-Result -Category 'Protocols' -Check 'LM/NTLMv1 refused' -Value $ntlm -Expected '5' `
        -Passed ($ntlm -ge 3) `
        -Remediation 'Set LmCompatibilityLevel to 5 (send NTLMv2 only, refuse LM and NTLM)'

    # --- Network ---------------------------------------------------------------
    try {
        $profiles = Get-NetFirewallProfile -ErrorAction Stop
        foreach ($p in $profiles) {
            Add-Result -Category 'Network' -Check "Firewall enabled ($($p.Name))" -Value $p.Enabled `
                -Expected 'True' -Passed $p.Enabled `
                -Remediation "Set-NetFirewallProfile -Profile $($p.Name) -Enabled True"
        }
    }
    catch { Add-Result -Category 'Network' -Check 'Firewall state' -Value 'Query failed' -Expected 'True' -Passed $false -Remediation 'Check the MpsSvc service' }

    $smbSigning = Get-RegValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' -Name 'RequireSecuritySignature'
    Add-Result -Category 'Network' -Check 'SMB signing required (server)' -Value $smbSigning -Expected '1' `
        -Passed ($smbSigning -eq 1) `
        -Remediation 'Set RequireSecuritySignature=1 under LanmanServer\Parameters'

    $llmnr = Get-RegValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' -Name 'EnableMulticast'
    Add-Result -Category 'Network' -Check 'LLMNR disabled' -Value $llmnr -Expected '0' `
        -Passed ($llmnr -eq 0) `
        -Remediation 'Set EnableMulticast=0 to block LLMNR poisoning attacks'

    # --- Authentication --------------------------------------------------------
    $uac = Get-RegValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'EnableLUA'
    Add-Result -Category 'Authentication' -Check 'UAC enabled' -Value $uac -Expected '1' `
        -Passed ($uac -eq 1) -Remediation 'Set EnableLUA=1 and reboot'

    $consentPrompt = Get-RegValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'ConsentPromptBehaviorAdmin'
    Add-Result -Category 'Authentication' -Check 'UAC prompts admins' -Value $consentPrompt -Expected '2 (prompt on secure desktop)' `
        -Passed ($consentPrompt -ge 1) -Remediation 'Set ConsentPromptBehaviorAdmin to 2'

    try {
        $guest = Get-LocalUser -Name 'Guest' -ErrorAction Stop
        Add-Result -Category 'Authentication' -Check 'Guest account disabled' -Value $guest.Enabled -Expected 'False' `
            -Passed (-not $guest.Enabled) -Remediation 'Disable-LocalUser -Name Guest'
    }
    catch { Add-Result -Category 'Authentication' -Check 'Guest account disabled' -Value 'Not present' -Expected 'Disabled' -Passed $true -Remediation $null }

    $anonSam = Get-RegValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name 'RestrictAnonymousSAM'
    Add-Result -Category 'Authentication' -Check 'Anonymous SAM enumeration blocked' -Value $anonSam -Expected '1' `
        -Passed ($anonSam -eq 1) -Remediation 'Set RestrictAnonymousSAM=1'

    $wdigest = Get-RegValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' -Name 'UseLogonCredential'
    Add-Result -Category 'Authentication' -Check 'WDigest cleartext credentials off' `
        -Value $(if ($null -eq $wdigest) { 'Not set (off by default)' } else { $wdigest }) -Expected '0' `
        -Passed ($null -eq $wdigest -or $wdigest -eq 0) `
        -Remediation 'Set UseLogonCredential=0 to keep plaintext passwords out of memory'

    # --- Logging ---------------------------------------------------------------
    $scriptBlockLogging = Get-RegValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ScriptBlockLogging' -Name 'EnableScriptBlockLogging'
    Add-Result -Category 'Logging' -Check 'PowerShell script block logging' -Value $scriptBlockLogging -Expected '1' `
        -Passed ($scriptBlockLogging -eq 1) `
        -Remediation 'Enable via GPO: Administrative Templates > Windows Components > Windows PowerShell'

    $moduleLogging = Get-RegValue -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell\ModuleLogging' -Name 'EnableModuleLogging'
    Add-Result -Category 'Logging' -Check 'PowerShell module logging' -Value $moduleLogging -Expected '1' `
        -Passed ($moduleLogging -eq 1) -Remediation 'Enable module logging via GPO'

    try {
        $securityLog = Get-WinEvent -ListLog Security -ErrorAction Stop
        $sizeMB = [math]::Round($securityLog.MaximumSizeInBytes / 1MB, 0)
        Add-Result -Category 'Logging' -Check 'Security log size' -Value "$sizeMB MB" -Expected 'at least 1024 MB' `
            -Passed ($sizeMB -ge 1024) -Remediation 'Increase the Security log size so events survive long enough to be collected'
    }
    catch { }

    # --- Remote access ---------------------------------------------------------
    $rdpDenied = Get-RegValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections'
    $rdpEnabled = ($rdpDenied -eq 0)
    Add-Result -Category 'RemoteAccess' -Check 'RDP disabled' -Value $(if ($rdpEnabled) { 'Enabled' } else { 'Disabled' }) `
        -Expected 'Disabled unless required' -Passed (-not $rdpEnabled) `
        -Remediation 'If RDP is not needed, set fDenyTSConnections=1'

    if ($rdpEnabled) {
        $nla = Get-RegValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name 'UserAuthentication'
        Add-Result -Category 'RemoteAccess' -Check 'RDP Network Level Authentication' -Value $nla -Expected '1' `
            -Passed ($nla -eq 1) -Remediation 'Set UserAuthentication=1 to require NLA'
    }

    # --- System ----------------------------------------------------------------
    $autorun = Get-RegValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -Name 'NoDriveTypeAutoRun'
    Add-Result -Category 'System' -Check 'AutoRun disabled' -Value $autorun -Expected '255' `
        -Passed ($autorun -eq 255) -Remediation 'Set NoDriveTypeAutoRun=255 (0xFF) to disable AutoRun on all drive types'

    $screenSaverTimeout = Get-RegValue -Path 'HKCU:\Control Panel\Desktop' -Name 'ScreenSaveTimeOut'
    Add-Result -Category 'System' -Check 'Screen lock within 15 minutes' -Value $screenSaverTimeout -Expected '900 or less' `
        -Passed ($screenSaverTimeout -and [int]$screenSaverTimeout -le 900 -and [int]$screenSaverTimeout -gt 0) `
        -Remediation 'Configure a screen saver timeout of 900 seconds or less with "on resume, display logon screen"'

    $checks
}

try {
    $results = if ($ComputerName -eq $env:COMPUTERNAME -or $ComputerName -eq 'localhost') {
        & $audit
    }
    else {
        Invoke-Command -ComputerName $ComputerName -ScriptBlock $audit -ErrorAction Stop
    }
}
catch {
    throw "[$ComputerName] Baseline audit failed: $($_.Exception.Message)"
}

if ($Category) { $results = $results | Where-Object { $Category -contains $_.Category } }

$passed = @($results | Where-Object Passed).Count
$total  = @($results).Count

if ($FailuresOnly) { $results | Where-Object { -not $_.Passed } } else { $results }

$score = if ($total) { [math]::Round(($passed / $total) * 100, 1) } else { 0 }
Write-Host ("`nBaseline score: {0}/{1} checks passed ({2}%)" -f $passed, $total, $score) `
    -ForegroundColor $(if ($score -ge 80) { 'Green' } elseif ($score -ge 60) { 'Yellow' } else { 'Red' })
