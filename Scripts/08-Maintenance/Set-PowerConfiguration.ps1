<#
.SYNOPSIS
    Reports and configures power plan settings, sleep behaviour and fast startup.

.DESCRIPTION
    Power settings cause a surprising number of support tickets: machines that will not wake
    for maintenance windows, laptops that sleep mid-presentation, and fast startup breaking
    updates. This script shows the current configuration and applies a named profile.

.PARAMETER PowerProfile
    Preset to apply: Balanced, HighPerformance, PowerSaver, AlwaysOn (never sleeps, for
    servers and kiosks), or Presentation (no sleep or display timeout while on AC).

.PARAMETER DisableFastStartup
    Turn off hybrid boot, which can prevent updates applying cleanly.

.PARAMETER DisableHibernation
    Turn hibernation off entirely and reclaim hiberfil.sys.

.PARAMETER ReportOnly
    Show the current configuration without changing anything. Default when no other switch
    is supplied.

.EXAMPLE
    .\Set-PowerConfiguration.ps1

.EXAMPLE
    .\Set-PowerConfiguration.ps1 -PowerProfile AlwaysOn -DisableFastStartup

.NOTES
    Part of the PowerShell Tool Box. Requires elevation to change settings.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Balanced', 'HighPerformance', 'PowerSaver', 'AlwaysOn', 'Presentation')]
    [string]$PowerProfile,

    [switch]$DisableFastStartup,
    [switch]$DisableHibernation,
    [switch]$ReportOnly
)

$makingChanges = $PowerProfile -or $DisableFastStartup -or $DisableHibernation
if ($ReportOnly) { $makingChanges = $false }

if ($makingChanges) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
        ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        throw 'Changing power settings requires an elevated PowerShell session.'
    }
}

# --- Current state -------------------------------------------------------------
function Get-PowerState {
    $schemes = & powercfg.exe /list 2>&1 | Out-String
    $active = if ($schemes -match 'Power Scheme GUID:\s*([0-9a-f-]+)\s*\(([^)]+)\)\s*\*') {
        [pscustomobject]@{ Guid = $Matches[1]; Name = $Matches[2] }
    } else { $null }

    $fastStartup = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' `
        -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled

    $hibernateEnabled = Test-Path -LiteralPath "$env:SystemDrive\hiberfil.sys"

    # Timeout values, in seconds, for the active scheme.
    $query = & powercfg.exe /query SCHEME_CURRENT SUB_SLEEP 2>&1 | Out-String
    $standbyAc = if ($query -match 'Current AC Power Setting Index:\s*0x([0-9a-f]+)') { [convert]::ToInt32($Matches[1], 16) } else { $null }

    $videoQuery = & powercfg.exe /query SCHEME_CURRENT SUB_VIDEO VIDEOIDLE 2>&1 | Out-String
    $videoAc = if ($videoQuery -match 'Current AC Power Setting Index:\s*0x([0-9a-f]+)') { [convert]::ToInt32($Matches[1], 16) } else { $null }
    $videoDc = if ($videoQuery -match 'Current DC Power Setting Index:\s*0x([0-9a-f]+)') { [convert]::ToInt32($Matches[1], 16) } else { $null }

    [pscustomobject]@{
        ComputerName         = $env:COMPUTERNAME
        ActivePlan           = $active.Name
        ActivePlanGuid       = $active.Guid
        FastStartupEnabled   = ($fastStartup -eq 1)
        HibernationEnabled   = $hibernateEnabled
        SleepTimeoutAcMin    = if ($null -ne $standbyAc) { [math]::Round($standbyAc / 60, 0) } else { $null }
        DisplayTimeoutAcMin  = if ($null -ne $videoAc)   { [math]::Round($videoAc / 60, 0) }   else { $null }
        DisplayTimeoutDcMin  = if ($null -ne $videoDc)   { [math]::Round($videoDc / 60, 0) }   else { $null }
        HiberfilSizeGB       = if ($hibernateEnabled) {
                                   try { [math]::Round((Get-Item -LiteralPath "$env:SystemDrive\hiberfil.sys" -Force).Length / 1GB, 2) } catch { $null }
                               } else { 0 }
        CheckedOn            = Get-Date
    }
}

$before = Get-PowerState

if (-not $makingChanges) {
    Write-Host 'Current power configuration:' -ForegroundColor Cyan
    return $before
}

# --- Apply a profile -----------------------------------------------------------
$schemeGuids = @{
    Balanced        = '381b4222-f694-41f0-9685-ff5bb260df2e'
    HighPerformance = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    PowerSaver      = 'a1841308-3541-4fab-bc81-f71556f20b4a'
}

$applied = [System.Collections.Generic.List[string]]::new()

if ($PowerProfile) {
    $targetGuid = switch ($PowerProfile) {
        'AlwaysOn'     { $schemeGuids.HighPerformance }
        'Presentation' { $schemeGuids.Balanced }
        default        { $schemeGuids[$PowerProfile] }
    }

    if ($PSCmdlet.ShouldProcess($PowerProfile, 'Apply power scheme')) {
        & powercfg.exe /setactive $targetGuid 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { $applied.Add("Activated the $PowerProfile base scheme") }
        else { Write-Warning "Could not activate the scheme (exit $LASTEXITCODE)." }

        # Timeouts, in minutes; 0 means never.
        $timeouts = switch ($PowerProfile) {
            'AlwaysOn'        { @{ StandbyAc = 0;  StandbyDc = 0;  MonitorAc = 0;  MonitorDc = 15; DiskAc = 0; HibernateAc = 0 } }
            'Presentation'    { @{ StandbyAc = 0;  StandbyDc = 30; MonitorAc = 0;  MonitorDc = 10; DiskAc = 0; HibernateAc = 0 } }
            'HighPerformance' { @{ StandbyAc = 0;  StandbyDc = 30; MonitorAc = 30; MonitorDc = 10; DiskAc = 0; HibernateAc = 0 } }
            'PowerSaver'      { @{ StandbyAc = 15; StandbyDc = 10; MonitorAc = 10; MonitorDc = 5;  DiskAc = 10; HibernateAc = 30 } }
            'Balanced'        { @{ StandbyAc = 30; StandbyDc = 15; MonitorAc = 15; MonitorDc = 10; DiskAc = 20; HibernateAc = 60 } }
        }

        & powercfg.exe /change standby-timeout-ac  $timeouts.StandbyAc   2>&1 | Out-Null
        & powercfg.exe /change standby-timeout-dc  $timeouts.StandbyDc   2>&1 | Out-Null
        & powercfg.exe /change monitor-timeout-ac  $timeouts.MonitorAc   2>&1 | Out-Null
        & powercfg.exe /change monitor-timeout-dc  $timeouts.MonitorDc   2>&1 | Out-Null
        & powercfg.exe /change disk-timeout-ac     $timeouts.DiskAc      2>&1 | Out-Null
        & powercfg.exe /change hibernate-timeout-ac $timeouts.HibernateAc 2>&1 | Out-Null

        $applied.Add("Timeouts set (sleep AC $($timeouts.StandbyAc)m, display AC $($timeouts.MonitorAc)m)")
    }
}

# --- Fast startup --------------------------------------------------------------
if ($DisableFastStartup) {
    if ($PSCmdlet.ShouldProcess('Fast Startup', 'Disable')) {
        try {
            Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' `
                -Name HiberbootEnabled -Value 0 -Type DWord -ErrorAction Stop
            $applied.Add('Fast startup (hybrid boot) disabled')
        }
        catch { Write-Warning "Could not disable fast startup: $($_.Exception.Message)" }
    }
}

# --- Hibernation ---------------------------------------------------------------
if ($DisableHibernation) {
    if ($PSCmdlet.ShouldProcess('Hibernation', 'Disable and remove hiberfil.sys')) {
        & powercfg.exe /hibernate off 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $applied.Add("Hibernation disabled, reclaiming $($before.HiberfilSizeGB) GB")
        }
        else { Write-Warning "powercfg /hibernate off returned exit code $LASTEXITCODE." }
    }
}

$after = Get-PowerState

[pscustomobject]@{
    ComputerName        = $env:COMPUTERNAME
    ProfileApplied      = $PowerProfile
    PlanBefore          = $before.ActivePlan
    PlanAfter           = $after.ActivePlan
    FastStartupBefore   = $before.FastStartupEnabled
    FastStartupAfter    = $after.FastStartupEnabled
    HibernationBefore   = $before.HibernationEnabled
    HibernationAfter    = $after.HibernationEnabled
    SleepTimeoutAcMin   = $after.SleepTimeoutAcMin
    DisplayTimeoutAcMin = $after.DisplayTimeoutAcMin
    SpaceReclaimedGB    = [math]::Max(0, $before.HiberfilSizeGB - $after.HiberfilSizeGB)
    ChangesApplied      = ($applied -join '; ')
    AppliedOn           = Get-Date
}
