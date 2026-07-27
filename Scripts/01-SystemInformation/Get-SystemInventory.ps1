<#
.SYNOPSIS
    Collects a full hardware and operating system inventory from one or more computers.

.DESCRIPTION
    Queries CIM/WMI for OS, CPU, memory, motherboard, BIOS and disk details and returns
    one object per computer. Useful for asset tracking, refresh planning and ticket notes.

.PARAMETER ComputerName
    One or more computers to query. Defaults to the local machine.

.PARAMETER Credential
    Credentials used for remote CIM sessions.

.EXAMPLE
    .\Get-SystemInventory.ps1

.EXAMPLE
    .\Get-SystemInventory.ps1 -ComputerName SRV01,SRV02 | Export-Csv .\inventory.csv -NoTypeInformation

.NOTES
    Part of the PowerShell Tool Box. Requires WinRM for remote targets.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]
    [string[]]$ComputerName = $env:COMPUTERNAME,

    [System.Management.Automation.PSCredential]$Credential
)

begin {
    function New-Session {
        param([string]$Name)
        if ($Name -eq $env:COMPUTERNAME -or $Name -eq 'localhost') { return $null }
        $params = @{ ComputerName = $Name; ErrorAction = 'Stop' }
        if ($Credential) { $params.Credential = $Credential }
        New-CimSession @params
    }
}

process {
    foreach ($computer in $ComputerName) {
        $session = $null
        try {
            $session = New-Session -Name $computer
            $common = @{ ErrorAction = 'Stop' }
            if ($session) { $common.CimSession = $session }

            $os      = Get-CimInstance -ClassName Win32_OperatingSystem @common
            $cs      = Get-CimInstance -ClassName Win32_ComputerSystem @common
            $bios    = Get-CimInstance -ClassName Win32_BIOS @common
            $cpu     = Get-CimInstance -ClassName Win32_Processor @common | Select-Object -First 1
            $disks   = Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' @common

            [pscustomobject]@{
                ComputerName    = $computer
                Manufacturer    = $cs.Manufacturer
                Model           = $cs.Model
                SerialNumber    = $bios.SerialNumber
                BiosVersion     = ($bios.SMBIOSBIOSVersion)
                OperatingSystem = $os.Caption
                OSVersion       = $os.Version
                OSBuild         = $os.BuildNumber
                Architecture    = $os.OSArchitecture
                InstallDate     = $os.InstallDate
                LastBootTime    = $os.LastBootUpTime
                Domain          = $cs.Domain
                CpuName         = $cpu.Name
                CpuCores        = $cpu.NumberOfCores
                CpuLogical      = $cpu.NumberOfLogicalProcessors
                MemoryGB        = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
                DiskCount       = @($disks).Count
                TotalDiskGB     = [math]::Round((($disks | Measure-Object -Property Size -Sum).Sum) / 1GB, 2)
                FreeDiskGB      = [math]::Round((($disks | Measure-Object -Property FreeSpace -Sum).Sum) / 1GB, 2)
                CollectedOn     = Get-Date
            }
        }
        catch {
            Write-Warning "[$computer] Inventory failed: $($_.Exception.Message)"
        }
        finally {
            if ($session) { Remove-CimSession -CimSession $session -ErrorAction SilentlyContinue }
        }
    }
}
