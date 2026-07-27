<#
.SYNOPSIS
    Reusable logging function with levels, rotation and console colour.

.DESCRIPTION
    Dot-source this script to get a Write-ScriptLog function in your own scripts, so every
    scheduled task in your estate logs the same way. Handles severity levels, automatic file
    rotation, structured output, and optional Windows event log entries.

.PARAMETER Message
    The message to log.

.PARAMETER Level
    Debug, Info, Warning, Error or Success. Default Info.

.PARAMETER LogPath
    Log file to write to. Defaults to the value of $Global:ScriptLogPath, or a file named
    after the calling script in %TEMP%.

.PARAMETER MaxSizeMB
    Rotate the log once it exceeds this size. Default 10.

.PARAMETER MaxArchives
    Number of rotated logs to keep. Default 5.

.PARAMETER NoConsole
    Write to the file only.

.PARAMETER EventLog
    Also write to the Windows Application event log.

.PARAMETER PassThru
    Emit a structured log record onto the pipeline. Off by default so logging calls do not
    contaminate the output of the script doing the logging.

.EXAMPLE
    . .\Write-ScriptLog.ps1
    Write-ScriptLog -Message 'Backup started' -Level Info
    Write-ScriptLog -Message 'Disk almost full' -Level Warning

.EXAMPLE
    . .\Write-ScriptLog.ps1
    $Global:ScriptLogPath = 'C:\Logs\nightly.log'
    Write-ScriptLog 'Job complete' -Level Success

.NOTES
    Part of the PowerShell Tool Box. Dot-source it (note the leading dot and space) rather
    than running it, or the function will not be available to your script.
#>

# Two blank lines above the first function are required for PowerShell to treat the block
# as help for the *script* rather than for the function that follows it.

function Write-ScriptLog {
    <#
    .SYNOPSIS
        Writes a timestamped, levelled log entry to a file and the console.
    .DESCRIPTION
        See the script header for full details. Set $Global:ScriptLogPath once at the top of
        your script to avoid passing -LogPath on every call.
    .EXAMPLE
        Write-ScriptLog 'Backup started' -Level Info
    .EXAMPLE
        Write-ScriptLog 'Disk almost full' -Level Warning -EventLog
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)]
        [string]$Message,

        [ValidateSet('Debug', 'Info', 'Warning', 'Error', 'Success')]
        [string]$Level = 'Info',

        [string]$LogPath,
        [int]$MaxSizeMB = 10,
        [int]$MaxArchives = 5,
        [switch]$NoConsole,
        [switch]$EventLog,
        [switch]$PassThru
    )

    process {
        # --- Resolve the log path ---
        if (-not $LogPath) {
            if ($Global:ScriptLogPath) {
                $LogPath = $Global:ScriptLogPath
            }
            else {
                $callerName = if ($MyInvocation.PSCommandPath) {
                    [System.IO.Path]::GetFileNameWithoutExtension($MyInvocation.PSCommandPath)
                } else { 'PowerShell' }
                $LogPath = Join-Path $env:TEMP "$callerName.log"
            }
        }

        $logDirectory = Split-Path -Path $LogPath -Parent
        if ($logDirectory -and -not (Test-Path -LiteralPath $logDirectory)) {
            New-Item -Path $logDirectory -ItemType Directory -Force | Out-Null
        }

        # --- Rotate if needed ---
        if (Test-Path -LiteralPath $LogPath) {
            $sizeMB = (Get-Item -LiteralPath $LogPath).Length / 1MB
            if ($sizeMB -ge $MaxSizeMB) {
                $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
                $archive = "$LogPath.$stamp"
                try {
                    Move-Item -LiteralPath $LogPath -Destination $archive -Force -ErrorAction Stop

                    # Prune old archives.
                    $pattern = "$(Split-Path -Path $LogPath -Leaf).*"
                    Get-ChildItem -LiteralPath $logDirectory -Filter $pattern -ErrorAction SilentlyContinue |
                        Sort-Object LastWriteTime -Descending |
                        Select-Object -Skip $MaxArchives |
                        Remove-Item -Force -ErrorAction SilentlyContinue
                }
                catch { Write-Verbose "Log rotation failed: $($_.Exception.Message)" }
            }
        }

        # --- Compose the entry ---
        $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        $entry = '{0} [{1,-7}] [{2}] {3}' -f $timestamp, $Level.ToUpper(), $env:USERNAME, $Message

        try {
            Add-Content -LiteralPath $LogPath -Value $entry -Encoding utf8 -ErrorAction Stop
        }
        catch {
            Write-Warning "Could not write to the log file '$LogPath': $($_.Exception.Message)"
        }

        # --- Console ---
        if (-not $NoConsole) {
            $colour = switch ($Level) {
                'Debug'   { 'DarkGray' }
                'Info'    { 'White' }
                'Warning' { 'Yellow' }
                'Error'   { 'Red' }
                'Success' { 'Green' }
            }
            switch ($Level) {
                'Debug'   { Write-Verbose $entry }
                'Warning' { Write-Warning $Message }
                'Error'   { Write-Host $entry -ForegroundColor $colour }
                default   { Write-Host $entry -ForegroundColor $colour }
            }
        }

        # --- Event log ---
        if ($EventLog) {
            try {
                $source = 'PSToolBox'
                if (-not [System.Diagnostics.EventLog]::SourceExists($source)) {
                    New-EventLog -LogName Application -Source $source -ErrorAction Stop
                }
                $entryType = switch ($Level) {
                    'Error'   { 'Error' }
                    'Warning' { 'Warning' }
                    default   { 'Information' }
                }
                Write-EventLog -LogName Application -Source $source -EventId 1000 `
                    -EntryType $entryType -Message $Message -ErrorAction Stop
            }
            catch {
                Write-Verbose "Event log write skipped (needs elevation for first use): $($_.Exception.Message)"
            }
        }

        # Only emit an object when asked; otherwise this would pollute the caller's pipeline.
        if ($PassThru) {
            [pscustomobject]@{
                Timestamp = $timestamp
                Level     = $Level
                Message   = $Message
                User      = $env:USERNAME
                Computer  = $env:COMPUTERNAME
                LogPath   = $LogPath
            }
        }
    }
}

# When run directly rather than dot-sourced, demonstrate and explain.
if ($MyInvocation.InvocationName -ne '.') {
    Write-Host 'Write-ScriptLog is meant to be dot-sourced:' -ForegroundColor Yellow
    Write-Host '    . .\Write-ScriptLog.ps1' -ForegroundColor Cyan
    Write-Host '    Write-ScriptLog "Something happened" -Level Info' -ForegroundColor Cyan
    Write-Host "`nDemonstration:" -ForegroundColor Yellow

    $demoLog = Join-Path $env:TEMP 'PSToolBox-demo.log'
    Write-ScriptLog -Message 'Script started'            -Level Info    -LogPath $demoLog
    Write-ScriptLog -Message 'Configuration file missing'-Level Warning -LogPath $demoLog
    Write-ScriptLog -Message 'Could not reach the server'-Level Error   -LogPath $demoLog
    Write-ScriptLog -Message 'Completed successfully'    -Level Success -LogPath $demoLog

    Write-Host "`nDemo log written to: $demoLog" -ForegroundColor Green
}
