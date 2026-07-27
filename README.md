# PowerShell Tool Box

A collection of **103 production-ready PowerShell scripts** for Windows administration —
inventory, disk and file management, networking, Active Directory, security auditing,
process and service control, patching, user accounts, and reporting.

Every script is standalone: copy the one you need, or clone the whole repo.

## What makes these different from a snippet dump

- **Comment-based help on all 103.** `Get-Help .\Script.ps1 -Full` works everywhere, with
  a synopsis, description, every parameter documented, and runnable examples.
- **Objects, not text.** Scripts emit `[pscustomobject]` rows, so you can pipe them into
  `Where-Object`, `Export-Csv`, `Format-Table`, or the reporting scripts in this repo.
- **`-WhatIf` on anything destructive.** Every script that changes system state declares
  `SupportsShouldProcess`, so you can preview before committing.
- **Failures are handled, not ignored.** An unreachable host or a locked file produces a
  warning and a result row, not a stack trace that aborts a fleet-wide run.
- **Validated.** All 103 parse cleanly and pass PSScriptAnalyzer (Error + Warning).

## Requirements

| | |
|---|---|
| PowerShell | 5.1 (ships with Windows) or PowerShell 7+ |
| OS | Windows 10/11, Server 2016+ |
| Elevation | Required by some scripts — marked <sup>admin</sup> below |
| RSAT | Required by the Active Directory scripts — marked <sup>RSAT</sup> below |

Scripts marked <sup>changes state</sup> modify the system. Run them with `-WhatIf` first.

## Quick start

```powershell
git clone https://github.com/Coach40oz/Powershell-Tool-Box.git
cd Powershell-Tool-Box

# Browse and run everything from an interactive menu
.\Scripts\10-Utilities\Show-ToolBoxMenu.ps1

# Or read the help for any single script
Get-Help .\Scripts\02-DiskAndStorage\Get-DiskSpaceReport.ps1 -Full
```

If scripts are blocked after download, unblock them:

```powershell
Get-ChildItem -Recurse -Filter *.ps1 | Unblock-File
```

## Things you can do in one line

```powershell
# Which servers are low on disk?
.\Scripts\02-DiskAndStorage\Get-DiskSpaceReport.ps1 -ComputerName (Get-Content .\servers.txt) -LowSpaceOnly

# Full morning health check across the fleet, problems only
.\Scripts\10-Utilities\Test-RemoteComputerHealth.ps1 -ComputerName (Get-Content .\servers.txt) -ProblemsOnly

# Find dormant AD accounts that are still enabled
.\Scripts\05-ActiveDirectory\Get-InactiveADUsers.ps1 -DaysInactive 90

# Who has local admin where they shouldn't?
.\Scripts\06-Security\Get-LocalAdminMembers.ps1 -ComputerName (Get-Content .\pcs.txt) `
    -ApprovedMember 'CORP\Domain Admins','Administrator' -UnexpectedOnly

# Reclaim disk space (preview first!)
.\Scripts\02-DiskAndStorage\Clear-TempFiles.ps1 -IncludeUserProfiles -WhatIf
```

## Composing scripts together

The utilities in `10-Utilities` are built to consume the output of everything else:

```powershell
# Disk report -> styled HTML with red/amber highlighting
.\Scripts\02-DiskAndStorage\Get-DiskSpaceReport.ps1 -ComputerName (Get-Content .\servers.txt) |
    .\Scripts\10-Utilities\ConvertTo-HtmlReport.ps1 -Title 'Disk Space' -Show `
        -HighlightRule @{ Status = { param($v) if ($v -eq 'Critical') { '#c0392b' } elseif ($v -eq 'Warning') { '#e67e22' } } }

# Same report, emailed instead
.\Scripts\02-DiskAndStorage\Get-DiskSpaceReport.ps1 -LowSpaceOnly |
    .\Scripts\10-Utilities\Send-ReportEmail.ps1 -To ops@corp.com -From reports@corp.com `
        -Subject 'Low disk space' -SmtpServer smtp.corp.com -AttachAsCsv

# Run it nightly at 03:00 as SYSTEM, with transcript logging
.\Scripts\10-Utilities\Register-MaintenanceTask.ps1 `
    -ScriptPath .\Scripts\02-DiskAndStorage\Clear-TempFiles.ps1 -Schedule Daily -At 03:00
```

## Script index

Legend: <sup>admin</sup> needs elevation &middot; <sup>RSAT</sup> needs the ActiveDirectory
module &middot; <sup>changes state</sup> modifies the system, supports `-WhatIf`.

### System Information

| Script | What it does |
|---|---|
| [`Export-SystemReportHtml`](Scripts/01-SystemInformation/Export-SystemReportHtml.ps1) | Builds a single self-contained HTML health report for a computer. |
| [`Get-BiosAndFirmwareInfo`](Scripts/01-SystemInformation/Get-BiosAndFirmwareInfo.ps1) <sup>admin</sup> | Reports BIOS/UEFI firmware details, boot mode and Secure Boot state. |
| [`Get-CpuMemoryUsage`](Scripts/01-SystemInformation/Get-CpuMemoryUsage.ps1) | Samples CPU and memory usage over a period and reports averages and peaks. |
| [`Get-DriverInventory`](Scripts/01-SystemInformation/Get-DriverInventory.ps1) | Inventories installed device drivers and highlights old or problem devices. |
| [`Get-HardwareHealth`](Scripts/01-SystemInformation/Get-HardwareHealth.ps1) | Summarises hardware health indicators: battery, memory pressure, disk status and thermals. |
| [`Get-InstalledSoftware`](Scripts/01-SystemInformation/Get-InstalledSoftware.ps1) | Lists installed software by reading the uninstall registry keys. |
| [`Get-MonitorInfo`](Scripts/01-SystemInformation/Get-MonitorInfo.ps1) | Lists attached monitors with manufacturer, model, serial number and year of manufacture. |
| [`Get-SystemInventory`](Scripts/01-SystemInformation/Get-SystemInventory.ps1) | Collects a full hardware and operating system inventory from one or more computers. |
| [`Get-SystemUptime`](Scripts/01-SystemInformation/Get-SystemUptime.ps1) | Reports how long each computer has been running since its last boot. |
| [`Get-WindowsLicenseStatus`](Scripts/01-SystemInformation/Get-WindowsLicenseStatus.ps1) | Reports Windows activation and licensing status. |

### Disk And Storage

| Script | What it does |
|---|---|
| [`Clear-TempFiles`](Scripts/02-DiskAndStorage/Clear-TempFiles.ps1) <sup>admin, changes state</sup> | Reclaims disk space by clearing temp folders, caches and Windows update leftovers. |
| [`Find-DuplicateFiles`](Scripts/02-DiskAndStorage/Find-DuplicateFiles.ps1) <sup>changes state</sup> | Finds duplicate files by content hash and reports the space they waste. |
| [`Find-LargeFiles`](Scripts/02-DiskAndStorage/Find-LargeFiles.ps1) <sup>admin</sup> | Finds the largest files under a path so you can work out where the disk went. |
| [`Get-DiskHealth`](Scripts/02-DiskAndStorage/Get-DiskHealth.ps1) | Reports physical disk health, wear level and SMART reliability counters. |
| [`Get-DiskSpaceReport`](Scripts/02-DiskAndStorage/Get-DiskSpaceReport.ps1) | Reports free space on fixed drives and flags volumes below a threshold. |
| [`Get-FolderSize`](Scripts/02-DiskAndStorage/Get-FolderSize.ps1) | Measures the size of subfolders under a path and shows what is consuming space. |
| [`Get-ShadowCopyReport`](Scripts/02-DiskAndStorage/Get-ShadowCopyReport.ps1) <sup>admin</sup> | Reports Volume Shadow Copy snapshots and the storage they consume. |
| [`Optimize-Volumes`](Scripts/02-DiskAndStorage/Optimize-Volumes.ps1) <sup>admin</sup> | Analyses volumes and defragments HDDs or TRIMs SSDs as appropriate. |
| [`Test-DiskPerformance`](Scripts/02-DiskAndStorage/Test-DiskPerformance.ps1) | Benchmarks sequential read and write throughput for a drive. |
| [`Watch-DiskSpace`](Scripts/02-DiskAndStorage/Watch-DiskSpace.ps1) | Continuously monitors free disk space and raises an alert when a drive drops too low. |

### File Management

| Script | What it does |
|---|---|
| [`Backup-Folder`](Scripts/03-FileManagement/Backup-Folder.ps1) | Backs up a folder using Robocopy, with optional rotation of dated backup sets. |
| [`Compress-OldLogs`](Scripts/03-FileManagement/Compress-OldLogs.ps1) | Compresses log files older than a given age into monthly ZIP archives. |
| [`Find-TextInFiles`](Scripts/03-FileManagement/Find-TextInFiles.ps1) | Searches file contents for a pattern and reports every match with context. |
| [`Get-FileHashReport`](Scripts/03-FileManagement/Get-FileHashReport.ps1) | Creates or verifies a manifest of file hashes for integrity checking. |
| [`Get-FileOwnerReport`](Scripts/03-FileManagement/Get-FileOwnerReport.ps1) | Reports who owns the files in a tree and flags orphaned SIDs. |
| [`Remove-OldFiles`](Scripts/03-FileManagement/Remove-OldFiles.ps1) <sup>changes state</sup> | Applies a retention policy to a folder, deleting files older than a given age. |
| [`Rename-FilesBulk`](Scripts/03-FileManagement/Rename-FilesBulk.ps1) | Renames files in bulk using find/replace, sequential numbering or date stamps. |
| [`Set-FolderPermissions`](Scripts/03-FileManagement/Set-FolderPermissions.ps1) <sup>changes state</sup> | Grants, revokes or resets NTFS permissions on a folder. |
| [`Split-LargeFile`](Scripts/03-FileManagement/Split-LargeFile.ps1) | Splits a large file into fixed-size chunks, or rejoins chunks back into the original. |
| [`Sync-Folders`](Scripts/03-FileManagement/Sync-Folders.ps1) | Compares two folders and reports or applies the differences. |

### Networking

| Script | What it does |
|---|---|
| [`Find-NetworkDevices`](Scripts/04-Networking/Find-NetworkDevices.ps1) | Discovers live hosts on a subnet and resolves their names and MAC addresses. |
| [`Get-DnsRecordReport`](Scripts/04-Networking/Get-DnsRecordReport.ps1) | Queries DNS records for one or more domains and compares answers across resolvers. |
| [`Get-NetworkAdapterInfo`](Scripts/04-Networking/Get-NetworkAdapterInfo.ps1) | Reports full IP configuration for every network adapter. |
| [`Get-OpenPorts`](Scripts/04-Networking/Get-OpenPorts.ps1) <sup>admin</sup> | Lists listening ports and active connections with the owning process. |
| [`Get-PublicIpInfo`](Scripts/04-Networking/Get-PublicIpInfo.ps1) | Retrieves the public IP address and geolocation details of the current connection. |
| [`Get-SmbShareReport`](Scripts/04-Networking/Get-SmbShareReport.ps1) | Reports SMB shares with their share permissions, NTFS permissions and open sessions. |
| [`Get-WifiProfileReport`](Scripts/04-Networking/Get-WifiProfileReport.ps1) <sup>admin</sup> | Lists the saved Wi-Fi profiles on the local machine. |
| [`Reset-NetworkStack`](Scripts/04-Networking/Reset-NetworkStack.ps1) <sup>admin, changes state</sup> | Resets the Windows TCP/IP stack, Winsock, DNS cache and DHCP lease. |
| [`Test-InternetSpeed`](Scripts/04-Networking/Test-InternetSpeed.ps1) | Measures download throughput and latency against public test endpoints. |
| [`Test-NetworkConnectivity`](Scripts/04-Networking/Test-NetworkConnectivity.ps1) | Runs a layered connectivity test: adapter, gateway, DNS, internet and named targets. |
| [`Test-PortConnectivity`](Scripts/04-Networking/Test-PortConnectivity.ps1) | Tests TCP connectivity to a set of hosts and ports, in parallel. |
| [`Trace-NetworkPath`](Scripts/04-Networking/Trace-NetworkPath.ps1) | Traces the route to a destination and measures latency and loss at every hop. |

### Active Directory

| Script | What it does |
|---|---|
| [`Copy-ADGroupMembership`](Scripts/05-ActiveDirectory/Copy-ADGroupMembership.ps1) <sup>RSAT, changes state</sup> | Copies group memberships from one Active Directory user to another. |
| [`Disable-InactiveADComputers`](Scripts/05-ActiveDirectory/Disable-InactiveADComputers.ps1) <sup>RSAT, changes state</sup> | Finds stale computer accounts in Active Directory and optionally disables them. |
| [`Get-ADGroupMembershipReport`](Scripts/05-ActiveDirectory/Get-ADGroupMembershipReport.ps1) <sup>RSAT</sup> | Reports Active Directory group membership, expanding nested groups. |
| [`Get-ADLockoutReport`](Scripts/05-ActiveDirectory/Get-ADLockoutReport.ps1) <sup>RSAT</sup> | Reports locked-out accounts and traces lockouts back to their source. |
| [`Get-ADPasswordExpiry`](Scripts/05-ActiveDirectory/Get-ADPasswordExpiry.ps1) <sup>RSAT</sup> | Reports when Active Directory user passwords expire and who needs warning. |
| [`Get-ADUserLastLogon`](Scripts/05-ActiveDirectory/Get-ADUserLastLogon.ps1) <sup>RSAT</sup> | Determines a user's true last logon by querying every domain controller. |
| [`Get-InactiveADUsers`](Scripts/05-ActiveDirectory/Get-InactiveADUsers.ps1) <sup>RSAT</sup> | Finds Active Directory user accounts that have not signed in recently. |
| [`New-ADUsersFromCsv`](Scripts/05-ActiveDirectory/New-ADUsersFromCsv.ps1) <sup>RSAT</sup> | Bulk-creates Active Directory users from a CSV file. |
| [`Test-ADHealth`](Scripts/05-ActiveDirectory/Test-ADHealth.ps1) <sup>RSAT</sup> | Runs a domain controller health check: services, replication, DNS, time and FSMO roles. |
| [`Unlock-ADUserAccount`](Scripts/05-ActiveDirectory/Unlock-ADUserAccount.ps1) <sup>RSAT</sup> | Unlocks Active Directory accounts and optionally resets their password. |

### Security

| Script | What it does |
|---|---|
| [`Get-AutorunEntries`](Scripts/06-Security/Get-AutorunEntries.ps1) <sup>admin</sup> | Lists everything configured to start automatically, with signature verification. |
| [`Get-BitLockerStatus`](Scripts/06-Security/Get-BitLockerStatus.ps1) <sup>admin, RSAT</sup> | Reports BitLocker encryption status for every volume, with recovery key escrow state. |
| [`Get-CertificateExpiryReport`](Scripts/06-Security/Get-CertificateExpiryReport.ps1) | Finds certificates nearing expiry in local stores and on remote HTTPS endpoints. |
| [`Get-DefenderStatus`](Scripts/06-Security/Get-DefenderStatus.ps1) | Reports Microsoft Defender antivirus health, signature age and recent detections. |
| [`Get-FailedLogonReport`](Scripts/06-Security/Get-FailedLogonReport.ps1) | Reports failed sign-in attempts from the Security event log. |
| [`Get-FirewallRuleReport`](Scripts/06-Security/Get-FirewallRuleReport.ps1) | Reports Windows Firewall profile state and rules, highlighting risky configurations. |
| [`Get-LocalAdminMembers`](Scripts/06-Security/Get-LocalAdminMembers.ps1) | Audits the members of the local Administrators group across computers. |
| [`Get-PasswordPolicyReport`](Scripts/06-Security/Get-PasswordPolicyReport.ps1) <sup>RSAT</sup> | Reports the effective password and lockout policy and compares it to a baseline. |
| [`Get-SecurityEventSummary`](Scripts/06-Security/Get-SecurityEventSummary.ps1) | Summarises security-relevant events: account changes, privilege use, log clearing. |
| [`Get-UsbDeviceHistory`](Scripts/06-Security/Get-UsbDeviceHistory.ps1) <sup>admin</sup> | Reports the USB storage devices that have been connected to a machine. |
| [`Test-SecurityBaseline`](Scripts/06-Security/Test-SecurityBaseline.ps1) <sup>admin</sup> | Runs a Windows security configuration audit against common hardening checks. |

### Processes And Services

| Script | What it does |
|---|---|
| [`Get-EventLogErrors`](Scripts/07-ProcessesAndServices/Get-EventLogErrors.ps1) | Pulls recent errors and critical events from the event logs and groups them by source. |
| [`Get-ScheduledTaskReport`](Scripts/07-ProcessesAndServices/Get-ScheduledTaskReport.ps1) | Reports scheduled tasks with their triggers, actions, run-as account and last result. |
| [`Get-ServiceAccountReport`](Scripts/07-ProcessesAndServices/Get-ServiceAccountReport.ps1) | Reports which identity each service runs as and flags risky configurations. |
| [`Get-ServiceDependencyMap`](Scripts/07-ProcessesAndServices/Get-ServiceDependencyMap.ps1) | Maps what a service depends on and what depends on it. |
| [`Get-StoppedAutoServices`](Scripts/07-ProcessesAndServices/Get-StoppedAutoServices.ps1) | Finds services set to start automatically that are not running, and can restart them. |
| [`Get-TopProcesses`](Scripts/07-ProcessesAndServices/Get-TopProcesses.ps1) | Shows the processes consuming the most CPU or memory, with owner and path. |
| [`Restart-ComputerSafely`](Scripts/07-ProcessesAndServices/Restart-ComputerSafely.ps1) <sup>changes state</sup> | Reboots computers with pre-flight checks, user warnings and post-reboot verification. |
| [`Restart-ServiceSafely`](Scripts/07-ProcessesAndServices/Restart-ServiceSafely.ps1) <sup>changes state</sup> | Restarts a service and its dependents in the correct order, verifying the result. |
| [`Stop-HungProcesses`](Scripts/07-ProcessesAndServices/Stop-HungProcesses.ps1) <sup>changes state</sup> | Finds processes that are not responding or exceeding resource limits, and can end them. |
| [`Watch-ProcessMemory`](Scripts/07-ProcessesAndServices/Watch-ProcessMemory.ps1) | Monitors a process's memory over time to detect a leak. |

### Maintenance

| Script | What it does |
|---|---|
| [`Backup-DeviceDrivers`](Scripts/08-Maintenance/Backup-DeviceDrivers.ps1) <sup>admin</sup> | Exports third-party device drivers so they can be reinstalled after a rebuild. |
| [`Get-InstalledHotfixes`](Scripts/08-Maintenance/Get-InstalledHotfixes.ps1) | Reports installed hotfixes and finds patch level gaps across a fleet. |
| [`Get-WindowsUpdateStatus`](Scripts/08-Maintenance/Get-WindowsUpdateStatus.ps1) <sup>admin</sup> | Reports available and recently installed Windows updates, plus update service health. |
| [`Install-WindowsUpdates`](Scripts/08-Maintenance/Install-WindowsUpdates.ps1) <sup>admin, changes state</sup> | Downloads and installs pending Windows updates, with control over reboots. |
| [`Invoke-SystemMaintenance`](Scripts/08-Maintenance/Invoke-SystemMaintenance.ps1) <sup>admin</sup> | Runs the standard Windows repair and maintenance sequence with results. |
| [`Reset-WindowsUpdateComponents`](Scripts/08-Maintenance/Reset-WindowsUpdateComponents.ps1) <sup>admin, changes state</sup> | Resets the Windows Update components to fix a stuck or failing update client. |
| [`Set-PowerConfiguration`](Scripts/08-Maintenance/Set-PowerConfiguration.ps1) <sup>admin</sup> | Reports and configures power plan settings, sleep behaviour and fast startup. |
| [`Test-PendingReboot`](Scripts/08-Maintenance/Test-PendingReboot.ps1) | Detects whether a computer is waiting for a reboot, and says why. |
| [`Uninstall-Software`](Scripts/08-Maintenance/Uninstall-Software.ps1) <sup>admin, changes state</sup> | Uninstalls software by name, using the registry uninstall string. |
| [`Update-WingetPackages`](Scripts/08-Maintenance/Update-WingetPackages.ps1) <sup>admin</sup> | Lists and installs available application updates using winget. |

### User Accounts

| Script | What it does |
|---|---|
| [`Add-UserToLocalGroup`](Scripts/09-UserAccounts/Add-UserToLocalGroup.ps1) <sup>changes state</sup> | Adds or removes users from local groups across multiple computers. |
| [`Export-UserEnvironment`](Scripts/09-UserAccounts/Export-UserEnvironment.ps1) | Captures a user's environment (drives, printers, settings) so it can be restored. |
| [`Get-LocalUserReport`](Scripts/09-UserAccounts/Get-LocalUserReport.ps1) | Reports local user accounts with password age, last logon and group membership. |
| [`Get-LoggedOnUsers`](Scripts/09-UserAccounts/Get-LoggedOnUsers.ps1) | Shows who is currently signed in to one or more computers, and how. |
| [`Get-RdpSessionReport`](Scripts/09-UserAccounts/Get-RdpSessionReport.ps1) | Reports Remote Desktop sessions, connection history and RDP configuration. |
| [`Get-UserLogonHistory`](Scripts/09-UserAccounts/Get-UserLogonHistory.ps1) | Builds a logon and logoff history for a machine from the Security event log. |
| [`Get-UserProfileReport`](Scripts/09-UserAccounts/Get-UserProfileReport.ps1) <sup>admin</sup> | Reports user profiles on a machine with their size, age and last use. |
| [`New-LocalUserAccount`](Scripts/09-UserAccounts/New-LocalUserAccount.ps1) <sup>admin</sup> | Creates a local user account with a strong generated password and group membership. |
| [`Remove-StaleUserProfiles`](Scripts/09-UserAccounts/Remove-StaleUserProfiles.ps1) <sup>admin, changes state</sup> | Removes unused local user profiles to reclaim disk space. |
| [`Reset-LocalUserPassword`](Scripts/09-UserAccounts/Reset-LocalUserPassword.ps1) <sup>admin, changes state</sup> | Resets a local account password and can unlock or enable the account. |

### Utilities

| Script | What it does |
|---|---|
| [`Backup-RegistryKey`](Scripts/10-Utilities/Backup-RegistryKey.ps1) <sup>admin</sup> | Exports registry keys to .reg files before you change them. |
| [`ConvertTo-HtmlReport`](Scripts/10-Utilities/ConvertTo-HtmlReport.ps1) | Converts pipeline objects into a styled, self-contained HTML report. |
| [`Get-PrinterReport`](Scripts/10-Utilities/Get-PrinterReport.ps1) | Reports installed printers, their ports, drivers and queue state. |
| [`Invoke-ParallelCommand`](Scripts/10-Utilities/Invoke-ParallelCommand.ps1) | Runs a script block against many computers in parallel with throttling and timeouts. |
| [`New-RandomPassword`](Scripts/10-Utilities/New-RandomPassword.ps1) | Generates strong random passwords or passphrases. |
| [`Register-MaintenanceTask`](Scripts/10-Utilities/Register-MaintenanceTask.ps1) <sup>admin</sup> | Registers any toolbox script as a scheduled task with sensible defaults. |
| [`Send-ReportEmail`](Scripts/10-Utilities/Send-ReportEmail.ps1) | Emails a report, converting pipeline objects into an HTML table. |
| [`Show-ToolBoxMenu`](Scripts/10-Utilities/Show-ToolBoxMenu.ps1) <sup>admin, RSAT</sup> | Interactive menu for browsing and running the scripts in this toolbox. |
| [`Test-RemoteComputerHealth`](Scripts/10-Utilities/Test-RemoteComputerHealth.ps1) | Runs a consolidated health check across many computers and scores each one. |
| [`Write-ScriptLog`](Scripts/10-Utilities/Write-ScriptLog.ps1) | Reusable logging function with levels, rotation and console colour. |



## Safety notes

- Scripts that delete data (`Remove-StaleUserProfiles`, `Remove-OldFiles`,
  `Find-DuplicateFiles -RemoveDuplicates`, `Clear-TempFiles`) are irreversible. Always run
  with `-WhatIf` and read the output before running for real.
- `New-ADUsersFromCsv`, `New-LocalUserAccount`, `Reset-LocalUserPassword` and
  `Unlock-ADUserAccount` return generated passwords in their output. Deliver them out of
  band and clear your console history afterwards.
- `Reset-NetworkStack -Level Full` and `Restart-ComputerSafely` will drop connections. Do
  not run them against a machine you are connected to over RDP.
- The security scripts are read-only audits intended for systems you administer.

## Repository layout

```
Scripts/
  01-SystemInformation/     Inventory, hardware, drivers, licensing
  02-DiskAndStorage/        Space, health, duplicates, cleanup
  03-FileManagement/        Backup, sync, retention, hashing, permissions
  04-Networking/            Connectivity, ports, DNS, discovery, shares
  05-ActiveDirectory/       Users, groups, computers, DC health
  06-Security/              Auditing, baselines, certificates, logons
  07-ProcessesAndServices/  Processes, services, scheduled tasks, events
  08-Maintenance/           Updates, repairs, drivers, power
  09-UserAccounts/          Local accounts, profiles, sessions
  10-Utilities/             Reporting, logging, parallelism, scheduling
```

## Contributing

Keep the house style: comment-based help with at least one example, `[CmdletBinding()]`,
`SupportsShouldProcess` on anything that changes state, objects on the pipeline rather than
`Write-Host`, and errors handled per-target so one bad host does not abort the run.

Before opening a PR:

```powershell
Invoke-ScriptAnalyzer -Path .\Scripts -Recurse -Severity Error,Warning
```

## License

MIT — see [LICENSE](LICENSE).
