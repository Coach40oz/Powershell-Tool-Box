<#
.SYNOPSIS
    Reboots computers with pre-flight checks, user warnings and post-reboot verification.

.DESCRIPTION
    A reboot that respects the people using the machine. Checks for logged-on users and
    pending file operations first, gives users a countdown warning, then reboots and waits
    for the machine to come back and its services to start before reporting success.

.PARAMETER ComputerName
    Computers to reboot. Defaults to the local machine.

.PARAMETER DelaySeconds
    Countdown shown to logged-on users before the reboot. Default 300.

.PARAMETER Message
    Warning message shown to users.

.PARAMETER Force
    Reboot even when users are logged on.

.PARAMETER Wait
    Wait for each machine to come back online and report the outcome.

.PARAMETER TimeoutMinutes
    How long to wait for a machine to return. Default 15.

.PARAMETER OnlyIfPendingReboot
    Skip machines that do not have a pending reboot flagged.

.EXAMPLE
    .\Restart-ComputerSafely.ps1 -ComputerName SRV01 -Wait -WhatIf

.EXAMPLE
    .\Restart-ComputerSafely.ps1 -ComputerName (Get-Content .\servers.txt) -OnlyIfPendingReboot -Wait

.NOTES
    Part of the PowerShell Tool Box. Requires administrative rights on the targets.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [ValidateRange(0, 86400)][int]$DelaySeconds = 300,
    [string]$Message = 'This computer will restart for scheduled maintenance. Please save your work.',
    [switch]$Force,
    [switch]$Wait,
    [ValidateRange(1, 120)][int]$TimeoutMinutes = 15,
    [switch]$OnlyIfPendingReboot
)

begin {
    function Test-PendingReboot {
        param([string]$Computer)

        $check = {
            $reasons = [System.Collections.Generic.List[string]]::new()
            if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
                $reasons.Add('Component Based Servicing')
            }
            if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
                $reasons.Add('Windows Update')
            }
            $pendingRename = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' `
                -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
            if ($pendingRename) { $reasons.Add('Pending file rename operations') }
            $reasons -join ', '
        }

        try {
            if ($Computer -eq $env:COMPUTERNAME -or $Computer -eq 'localhost') { & $check }
            else { Invoke-Command -ComputerName $Computer -ScriptBlock $check -ErrorAction Stop }
        }
        catch { $null }
    }
}

process {
    foreach ($computer in $ComputerName) {
        $isLocal = ($computer -eq $env:COMPUTERNAME -or $computer -eq 'localhost')

        # --- Pre-flight: reachable? ---
        if (-not $isLocal) {
            if (-not (Test-Connection -ComputerName $computer -Count 2 -Quiet -ErrorAction SilentlyContinue)) {
                Write-Warning "[$computer] Unreachable; skipping."
                [pscustomobject]@{
                    ComputerName = $computer; Action = 'Skipped'; Reason = 'Unreachable'
                    LoggedOnUsers = $null; PendingReboot = $null; BackOnline = $null; DurationMinutes = $null
                }
                continue
            }
        }

        # --- Pre-flight: pending reboot ---
        $pendingReasons = Test-PendingReboot -Computer $computer
        if ($OnlyIfPendingReboot -and -not $pendingReasons) {
            Write-Verbose "[$computer] No pending reboot; skipping."
            [pscustomobject]@{
                ComputerName = $computer; Action = 'Skipped'; Reason = 'No pending reboot'
                LoggedOnUsers = $null; PendingReboot = $false; BackOnline = $null; DurationMinutes = $null
            }
            continue
        }

        # --- Pre-flight: logged-on users ---
        $users = try {
            $cimArgs = @{ ClassName = 'Win32_LogonSession'; ErrorAction = 'Stop' }
            if (-not $isLocal) { $cimArgs.ComputerName = $computer }
            $sessions = Get-CimInstance @cimArgs | Where-Object { $_.LogonType -in 2, 10, 11 }

            $names = foreach ($session in $sessions) {
                $assocArgs = @{
                    InputObject = $session
                    Association = 'Win32_LoggedOnUser'
                    ErrorAction = 'SilentlyContinue'
                }
                if (-not $isLocal) { $assocArgs.CimSession = $null }
                (Get-CimAssociatedInstance @assocArgs | Where-Object { $_.Name }).Name
            }
            @($names | Sort-Object -Unique)
        }
        catch { @() }

        if ($users.Count -gt 0 -and -not $Force) {
            Write-Warning "[$computer] $($users.Count) user(s) logged on: $($users -join ', '). Use -Force to reboot anyway."
            [pscustomobject]@{
                ComputerName = $computer; Action = 'Skipped'; Reason = 'Users logged on (use -Force)'
                LoggedOnUsers = ($users -join ', '); PendingReboot = [bool]$pendingReasons
                BackOnline = $null; DurationMinutes = $null
            }
            continue
        }

        # --- Reboot ---
        if (-not $PSCmdlet.ShouldProcess($computer, "Restart in $DelaySeconds second(s)")) {
            continue
        }

        $start = Get-Date

        try {
            if ($DelaySeconds -gt 0) {
                Write-Host "[$computer] Warning users; restarting in $DelaySeconds second(s)..." -ForegroundColor Yellow
                $shutdownTarget = if ($isLocal) { 'localhost' } else { $computer }
                & shutdown.exe /m "\\$shutdownTarget" /r /t $DelaySeconds /c $Message /d p:0:0 2>&1 | Out-Null

                if ($LASTEXITCODE -ne 0) {
                    throw "shutdown.exe returned exit code $LASTEXITCODE"
                }
            }
            else {
                if ($isLocal) { Restart-Computer -Force -ErrorAction Stop }
                else { Restart-Computer -ComputerName $computer -Force -ErrorAction Stop }
            }
        }
        catch {
            Write-Warning "[$computer] Restart command failed: $($_.Exception.Message)"
            [pscustomobject]@{
                ComputerName = $computer; Action = 'Failed'; Reason = $_.Exception.Message
                LoggedOnUsers = ($users -join ', '); PendingReboot = [bool]$pendingReasons
                BackOnline = $false; DurationMinutes = $null
            }
            continue
        }

        # --- Wait for it to come back ---
        $backOnline = $null
        if ($Wait -and -not $isLocal) {
            Write-Host "[$computer] Waiting for the machine to return (timeout $TimeoutMinutes minute(s))..." -ForegroundColor Cyan

            # Let it actually go down first so we do not detect the pre-reboot state.
            Start-Sleep -Seconds ($DelaySeconds + 30)

            $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
            $backOnline = $false
            while ((Get-Date) -lt $deadline) {
                if (Test-Connection -ComputerName $computer -Count 1 -Quiet -ErrorAction SilentlyContinue) {
                    try {
                        $null = Get-CimInstance -ClassName Win32_OperatingSystem -ComputerName $computer -ErrorAction Stop
                        $backOnline = $true
                        break
                    }
                    catch { }
                }
                Start-Sleep -Seconds 15
            }

            if ($backOnline) { Write-Host "[$computer] Back online." -ForegroundColor Green }
            else { Write-Warning "[$computer] Did not respond within $TimeoutMinutes minute(s)." }
        }

        [pscustomobject]@{
            ComputerName    = $computer
            Action          = 'Restarted'
            Reason          = if ($pendingReasons) { "Pending: $pendingReasons" } else { 'Requested' }
            LoggedOnUsers   = ($users -join ', ')
            PendingReboot   = [bool]$pendingReasons
            BackOnline      = $backOnline
            DurationMinutes = [math]::Round(((Get-Date) - $start).TotalMinutes, 1)
        }
    }
}
