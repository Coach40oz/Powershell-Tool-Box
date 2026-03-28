# Powershell-Tool-Box

This is meant to be used for your everyday needs. A collection of 50 PowerShell scripts organized by category to help new IT techs automate common tasks.

## Categories

### SystemInfo (01-05)
| # | Script | Description |
|---|--------|-------------|
| 01 | Get-SystemInventory | Collects full hardware and OS inventory |
| 02 | Get-InstalledSoftware | Lists all installed software from the registry |
| 03 | Get-UptimeReport | Shows system uptime and last boot time |
| 04 | Get-DiskHealth | Reports disk space with color-coded warnings |
| 05 | Get-TopProcesses | Shows top processes by CPU and memory |

### Networking (06-10)
| # | Script | Description |
|---|--------|-------------|
| 06 | Test-PortScan | Tests TCP connectivity to specified ports |
| 07 | Get-PublicIP | Retrieves public IP and geolocation info |
| 08 | Get-NetworkAdapterReport | Lists adapters with IP, gateway, and DNS |
| 09 | Test-DNSResolution | Tests DNS resolution for a list of hostnames |
| 10 | Watch-NetworkLatency | Monitors latency with timestamped output |

### ActiveDirectory (11-15)
| # | Script | Description |
|---|--------|-------------|
| 11 | Get-ADUserReport | Generates user report with key attributes |
| 12 | Find-LockedOutAccounts | Finds all currently locked-out accounts |
| 13 | Get-StaleComputers | Finds inactive computer accounts |
| 14 | Get-GroupMembership | Lists group members or user's groups |
| 15 | Get-PasswordExpiringUsers | Finds users with soon-to-expire passwords |

### FileManagement (16-20)
| # | Script | Description |
|---|--------|-------------|
| 16 | Find-LargeFiles | Finds the largest files in a directory tree |
| 17 | Find-DuplicateFiles | Detects duplicate files using SHA256 hashing |
| 18 | Backup-FilesWithTimestamp | Creates timestamped backup copies |
| 19 | Set-BulkRename | Bulk renames files with find-and-replace |
| 20 | Watch-FolderChanges | Monitors a folder for real-time changes |

### Security (21-25)
| # | Script | Description |
|---|--------|-------------|
| 21 | Get-LocalAdmins | Lists local Administrators group members |
| 22 | Get-OpenShares | Audits SMB shares and their permissions |
| 23 | Get-FailedLogins | Retrieves failed login attempts from event logs |
| 24 | Get-FirewallRulesAudit | Exports enabled firewall rules for review |
| 25 | Test-SSLCertificate | Checks SSL certificate expiration dates |

### Automation (26-30)
| # | Script | Description |
|---|--------|-------------|
| 26 | New-ScheduledTaskWrapper | Creates scheduled tasks from simple parameters |
| 27 | Install-CommonSoftware | Installs standard software via winget |
| 28 | Set-WindowsDefaults | Applies common Windows config for new workstations |
| 29 | Export-EventLogSummary | Exports critical/error events to CSV |
| 30 | Clear-TempFiles | Cleans up temp files to reclaim disk space |

### Monitoring (31-35)
| # | Script | Description |
|---|--------|-------------|
| 31 | Watch-ServiceStatus | Monitors critical services for outages |
| 32 | Get-MemoryUsageReport | Reports system memory with process breakdown |
| 33 | Get-PendingReboot | Checks if a reboot is pending |
| 34 | Get-PrinterStatus | Lists printers and queue status |
| 35 | Test-WebsiteHealth | Checks website availability and response time |

### CloudOps (36-40)
| # | Script | Description |
|---|--------|-------------|
| 36 | Get-AzureVMStatus | Lists Azure VMs and their power state |
| 37 | Get-AzureResourceCost | Retrieves Azure cost data by service |
| 38 | Test-AzureConnectivity | Tests connectivity to Azure/M365 endpoints |
| 39 | Sync-AzureBlobBackup | Uploads files to Azure Blob Storage |
| 40 | Get-M365LicenseReport | Reports Microsoft 365 license usage |

### UserManagement (41-45)
| # | Script | Description |
|---|--------|-------------|
| 41 | New-LocalUser | Creates local user accounts with options |
| 42 | Disable-InactiveUsers | Disables AD accounts with no recent logon |
| 43 | Get-UserLoginHistory | Retrieves login history from event logs |
| 44 | Reset-UserPassword | Resets AD password and unlocks account |
| 45 | New-BulkADUsers | Creates AD users in bulk from CSV |

### Utilities (46-50)
| # | Script | Description |
|---|--------|-------------|
| 46 | ConvertTo-Base64 | Encodes/decodes text and files to Base64 |
| 47 | New-RandomPassword | Generates secure random passwords |
| 48 | Send-EmailReport | Sends email with optional attachment via SMTP |
| 49 | Export-RegistryBackup | Exports registry keys for backup |
| 50 | Get-WeatherReport | Fetches weather from the terminal |

## Usage

Each script includes comment-based help. Run `Get-Help .\scriptname.ps1 -Full` for detailed usage, parameters, and examples.

## Requirements

- **Windows PowerShell 5.1** or **PowerShell 7+**
- Some scripts require **Administrator** privileges (noted with `#Requires -RunAsAdministrator`)
- Active Directory scripts require the **ActiveDirectory** module (`RSAT`)
- Azure scripts require the **Az** module
- M365 scripts require the **Microsoft.Graph** module
