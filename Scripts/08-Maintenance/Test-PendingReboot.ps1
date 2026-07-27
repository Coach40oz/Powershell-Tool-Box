<#
.SYNOPSIS
    Detects whether a computer is waiting for a reboot, and says why.

.DESCRIPTION
    Checks every location Windows records a pending reboot: Component Based Servicing,
    Windows Update, pending file renames, a pending computer rename, SCCM's client, and
    pending domain join. Knowing which one is set tells you whether the reboot is urgent.

.PARAMETER ComputerName
    Computers to check. Defaults to the local machine.

.PARAMETER PendingOnly
    Only return computers that need a reboot.

.EXAMPLE
    .\Test-PendingReboot.ps1

.EXAMPLE
    .\Test-PendingReboot.ps1 -ComputerName (Get-Content .\servers.txt) -PendingOnly |
        Format-Table ComputerName, Reasons, UptimeDays

.NOTES
    Part of the PowerShell Tool Box. Requires remote registry access for remote targets.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [switch]$PendingOnly
)

begin {
    $check = {
        $reasons = [System.Collections.Generic.List[string]]::new()
        $details = [System.Collections.Generic.List[string]]::new()

        # Component Based Servicing
        if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
            $reasons.Add('Component Based Servicing')
            $details.Add('A servicing operation (feature or update) is waiting to finish')
        }

        # Windows Update
        if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
            $reasons.Add('Windows Update')
            $details.Add('An installed update requires a reboot')
        }
        if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\PostRebootReporting') {
            $reasons.Add('Windows Update post-reboot reporting')
            $details.Add('Update reporting is waiting for a reboot')
        }

        # Pending file rename operations
        $pendingRename = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' `
            -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
        if ($pendingRename) {
            $reasons.Add('Pending file rename operations')
            $details.Add("$(@($pendingRename).Count) file operation(s) queued for the next boot")
        }

        # Computer rename
        $activeName  = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName' `
            -Name ComputerName -ErrorAction SilentlyContinue).ComputerName
        $pendingName = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' `
            -Name ComputerName -ErrorAction SilentlyContinue).ComputerName
        if ($activeName -and $pendingName -and $activeName -ne $pendingName) {
            $reasons.Add('Computer rename')
            $details.Add("Rename from '$activeName' to '$pendingName' pending")
        }

        # Domain join
        if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\JoinDomain') {
            $reasons.Add('Domain join')
            $details.Add('A domain join is waiting for a reboot')
        }
        if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\AvoidSpnSet') {
            $reasons.Add('Domain join (SPN)')
            $details.Add('Domain join SPN registration is pending')
        }

        # Configuration Manager client
        try {
            $ccm = Invoke-CimMethod -Namespace 'root\ccm\ClientSDK' -ClassName CCM_ClientUtilities `
                -MethodName DetermineIfRebootPending -ErrorAction Stop
            if ($ccm.RebootPending -or $ccm.IsHardRebootPending) {
                $reasons.Add('Configuration Manager')
                $details.Add("SCCM reports a reboot is pending (hard reboot: $($ccm.IsHardRebootPending))")
            }
        }
        catch { }  # SCCM client is not installed; not an error.

        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue

        [pscustomobject]@{
            ComputerName  = $env:COMPUTERNAME
            RebootPending = ($reasons.Count -gt 0)
            ReasonCount   = $reasons.Count
            Reasons       = ($reasons -join '; ')
            Details       = ($details -join ' | ')
            LastBootTime  = $os.LastBootUpTime
            UptimeDays    = if ($os) { [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1) } else { $null }
            CheckedOn     = Get-Date
        }
    }
}

process {
    foreach ($computer in $ComputerName) {
        try {
            $result = if ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost') {
                & $check
            }
            else {
                Invoke-Command -ComputerName $computer -ScriptBlock $check -ErrorAction Stop
            }

            if ($PendingOnly -and -not $result.RebootPending) { continue }
            $result
        }
        catch {
            Write-Warning "[$computer] Reboot check failed: $($_.Exception.Message)"
            [pscustomobject]@{
                ComputerName  = $computer
                RebootPending = $null
                ReasonCount   = $null
                Reasons       = "Query failed: $($_.Exception.Message)"
                Details       = $null
                LastBootTime  = $null
                UptimeDays    = $null
                CheckedOn     = Get-Date
            }
        }
    }
}
