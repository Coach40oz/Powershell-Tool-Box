<#
.SYNOPSIS
    Collects a full hardware and OS inventory of the local machine.
.DESCRIPTION
    Gathers CPU, RAM, disk, OS version, and BIOS details into a structured report.
.EXAMPLE
    .\01-Get-SystemInventory.ps1
#>

$computerSystem = Get-CimInstance -ClassName Win32_ComputerSystem
$os = Get-CimInstance -ClassName Win32_OperatingSystem
$cpu = Get-CimInstance -ClassName Win32_Processor
$bios = Get-CimInstance -ClassName Win32_BIOS
$disks = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType=3"

[PSCustomObject]@{
    ComputerName   = $computerSystem.Name
    Manufacturer   = $computerSystem.Manufacturer
    Model          = $computerSystem.Model
    OS             = $os.Caption
    OSVersion      = $os.Version
    CPU            = $cpu.Name
    CPUCores       = $cpu.NumberOfCores
    TotalRAM_GB    = [math]::Round($computerSystem.TotalPhysicalMemory / 1GB, 2)
    BIOSVersion    = $bios.SMBIOSBIOSVersion
    Disks          = ($disks | ForEach-Object {
        [PSCustomObject]@{
            Drive      = $_.DeviceID
            Size_GB    = [math]::Round($_.Size / 1GB, 2)
            Free_GB    = [math]::Round($_.FreeSpace / 1GB, 2)
        }
    })
} | Format-List
