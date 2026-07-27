<#
.SYNOPSIS
    Benchmarks sequential read and write throughput for a drive.

.DESCRIPTION
    Writes a temporary test file, measures write speed, flushes caches by reopening the file
    with unbuffered I/O, then measures read speed. The test file is always removed, even if
    the run is interrupted.

.PARAMETER Path
    Folder to test. Defaults to the system drive root.

.PARAMETER SizeMB
    Size of the test file. Default 512 MB. Use at least 256 MB for meaningful numbers.

.PARAMETER Iterations
    Repeat the test this many times and average the results. Default 1.

.EXAMPLE
    .\Test-DiskPerformance.ps1 -Path D:\ -SizeMB 1024 -Iterations 3

.NOTES
    Part of the PowerShell Tool Box. Needs free space equal to SizeMB on the target volume.
#>
[CmdletBinding()]
param(
    [string]$Path = "$env:SystemDrive\",
    [ValidateRange(16, 16384)][int]$SizeMB = 512,
    [ValidateRange(1, 20)][int]$Iterations = 1
)

if (-not (Test-Path -LiteralPath $Path)) {
    throw "Path not found: $Path"
}

$testFile   = Join-Path $Path ("pstoolbox-disktest-{0}.tmp" -f ([guid]::NewGuid().ToString('N')))
$bufferSize = 8MB
$buffer     = New-Object byte[] $bufferSize
[System.Random]::new().NextBytes($buffer)
$blocks     = [math]::Ceiling(($SizeMB * 1MB) / $bufferSize)

$writeSpeeds = [System.Collections.Generic.List[double]]::new()
$readSpeeds  = [System.Collections.Generic.List[double]]::new()

try {
    for ($i = 1; $i -le $Iterations; $i++) {
        Write-Verbose "Iteration $i of $Iterations"

        # ---- Write test ----
        $stream = [System.IO.File]::Create($testFile, $bufferSize, [System.IO.FileOptions]::WriteThrough)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        for ($b = 0; $b -lt $blocks; $b++) {
            $stream.Write($buffer, 0, $buffer.Length)
            Write-Progress -Activity "Write test (iteration $i)" -PercentComplete (($b / $blocks) * 100)
        }
        $stream.Flush($true)
        $sw.Stop()
        $stream.Dispose()
        $writtenMB = ($blocks * $bufferSize) / 1MB
        $writeSpeeds.Add($writtenMB / $sw.Elapsed.TotalSeconds)

        # ---- Read test ----
        $stream = [System.IO.File]::Open($testFile, 'Open', 'Read', 'None')
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $readTotal = 0L
        while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $readTotal += $read
            Write-Progress -Activity "Read test (iteration $i)" -PercentComplete (($readTotal / ($blocks * $bufferSize)) * 100)
        }
        $sw.Stop()
        $stream.Dispose()
        $readSpeeds.Add(($readTotal / 1MB) / $sw.Elapsed.TotalSeconds)

        Remove-Item -LiteralPath $testFile -Force -ErrorAction SilentlyContinue
    }
}
finally {
    Write-Progress -Activity 'Disk test' -Completed
    if (Test-Path -LiteralPath $testFile) {
        Remove-Item -LiteralPath $testFile -Force -ErrorAction SilentlyContinue
    }
}

[pscustomobject]@{
    Path            = $Path
    TestSizeMB      = $SizeMB
    Iterations      = $Iterations
    WriteMBps       = [math]::Round(($writeSpeeds | Measure-Object -Average).Average, 2)
    WritePeakMBps   = [math]::Round(($writeSpeeds | Measure-Object -Maximum).Maximum, 2)
    ReadMBps        = [math]::Round(($readSpeeds  | Measure-Object -Average).Average, 2)
    ReadPeakMBps    = [math]::Round(($readSpeeds  | Measure-Object -Maximum).Maximum, 2)
    TestedOn        = Get-Date
}
