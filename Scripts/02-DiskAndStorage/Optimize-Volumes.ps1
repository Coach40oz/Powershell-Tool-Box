<#
.SYNOPSIS
    Analyses volumes and defragments HDDs or TRIMs SSDs as appropriate.

.DESCRIPTION
    Checks fragmentation on each fixed volume and only acts where it helps: full defrag for
    spinning disks over the fragmentation threshold, ReTrim for solid state. Running a
    defrag pass on an SSD wastes write cycles, so this script refuses to do it.

.PARAMETER DriveLetter
    Specific drive letters to process. Defaults to all fixed volumes.

.PARAMETER FragmentationThreshold
    Percent fragmentation above which an HDD is defragmented. Default 10.

.PARAMETER AnalyzeOnly
    Report fragmentation without changing anything.

.EXAMPLE
    .\Optimize-Volumes.ps1 -AnalyzeOnly

.EXAMPLE
    .\Optimize-Volumes.ps1 -DriveLetter C,D -FragmentationThreshold 5

.NOTES
    Part of the PowerShell Tool Box. Requires elevation and the Storage module.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string[]]$DriveLetter,
    [ValidateRange(1, 100)][int]$FragmentationThreshold = 10,
    [switch]$AnalyzeOnly
)

try {
    $volumes = Get-Volume -ErrorAction Stop |
        Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter -and $_.FileSystem -in 'NTFS', 'ReFS' }
}
catch {
    throw "Could not enumerate volumes. The Storage module is required: $($_.Exception.Message)"
}

if ($DriveLetter) {
    $wanted  = $DriveLetter | ForEach-Object { $_.TrimEnd(':') }
    $volumes = $volumes | Where-Object { $wanted -contains $_.DriveLetter }
}

foreach ($volume in $volumes) {
    $letter = $volume.DriveLetter

    # Determine media type from the underlying physical disk.
    $mediaType = try {
        $partition = Get-Partition -DriveLetter $letter -ErrorAction Stop
        (Get-PhysicalDisk -ErrorAction Stop |
            Where-Object DeviceId -eq (Get-Disk -Number $partition.DiskNumber).Number).MediaType
    } catch { 'Unknown' }

    Write-Verbose "Analysing volume ${letter}: ($mediaType)"

    $analysis = try {
        Optimize-Volume -DriveLetter $letter -Analyze -Verbose:$false -ErrorAction Stop
        (Get-Volume -DriveLetter $letter | Get-StorageJob -ErrorAction SilentlyContinue) | Out-Null
        # Fragmentation is exposed through the defrag analysis WMI class.
        $defragAnalysis = Get-CimInstance -ClassName Win32_Volume -Filter "DriveLetter='${letter}:'" -ErrorAction Stop |
            Invoke-CimMethod -MethodName DefragAnalysis -ErrorAction Stop
        $defragAnalysis.DefragAnalysis.FilePercentFragmentation
    } catch {
        Write-Warning "[${letter}:] Analysis failed: $($_.Exception.Message)"
        $null
    }

    $action = if ($AnalyzeOnly) { 'None (analyze only)' }
              elseif ($mediaType -eq 'SSD') { 'ReTrim' }
              elseif ($null -ne $analysis -and $analysis -ge $FragmentationThreshold) { 'Defrag' }
              else { 'None (below threshold)' }

    if ($action -in 'ReTrim', 'Defrag') {
        if ($PSCmdlet.ShouldProcess("${letter}:", $action)) {
            try {
                switch ($action) {
                    'ReTrim' { Optimize-Volume -DriveLetter $letter -ReTrim -Verbose:$false -ErrorAction Stop }
                    'Defrag' { Optimize-Volume -DriveLetter $letter -Defrag -Verbose:$false -ErrorAction Stop }
                }
            }
            catch {
                Write-Warning "[${letter}:] $action failed: $($_.Exception.Message)"
                $action = "Failed: $action"
            }
        }
    }

    [pscustomobject]@{
        Drive              = "${letter}:"
        Label              = $volume.FileSystemLabel
        MediaType          = $mediaType
        SizeGB             = [math]::Round($volume.Size / 1GB, 2)
        FreeGB             = [math]::Round($volume.SizeRemaining / 1GB, 2)
        FragmentationPct   = $analysis
        ActionTaken        = $action
        CompletedOn        = Get-Date
    }
}
