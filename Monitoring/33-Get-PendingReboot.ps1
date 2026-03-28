<#
.SYNOPSIS
    Checks if the system has a pending reboot.
.DESCRIPTION
    Inspects multiple registry keys and system flags to determine if a reboot is required.
.PARAMETER ComputerName
    Computer(s) to check. Default is the local machine.
.EXAMPLE
    .\33-Get-PendingReboot.ps1
#>

param(
    [string[]]$ComputerName = $env:COMPUTERNAME
)

foreach ($computer in $ComputerName) {
    $pendingReboot = $false
    $reasons = @()

    # Component Based Servicing
    $cbs = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing" `
        -Name RebootPending -ErrorAction SilentlyContinue
    if ($cbs) { $pendingReboot = $true; $reasons += "Component Based Servicing" }

    # Windows Update
    $wu = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update" `
        -Name RebootRequired -ErrorAction SilentlyContinue
    if ($wu) { $pendingReboot = $true; $reasons += "Windows Update" }

    # Pending File Rename
    $pfr = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager" `
        -Name PendingFileRenameOperations -ErrorAction SilentlyContinue
    if ($pfr.PendingFileRenameOperations) { $pendingReboot = $true; $reasons += "Pending File Rename" }

    # SCCM Client
    try {
        $sccm = Invoke-CimMethod -Namespace "root\ccm\ClientSDK" -ClassName CCM_ClientUtilities `
            -MethodName DetermineIfRebootPending -ErrorAction Stop
        if ($sccm.RebootPending) { $pendingReboot = $true; $reasons += "SCCM" }
    }
    catch {}

    [PSCustomObject]@{
        Computer     = $computer
        RebootNeeded = $pendingReboot
        Reasons      = ($reasons -join ', ')
    }
}
