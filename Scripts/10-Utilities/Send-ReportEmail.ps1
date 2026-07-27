<#
.SYNOPSIS
    Emails a report, converting pipeline objects into an HTML table.

.DESCRIPTION
    Takes the output of any other script in this toolbox and sends it as a formatted email,
    so scheduled reports arrive readable rather than as a CSV nobody opens. Uses the .NET
    SMTP client rather than the deprecated Send-MailMessage cmdlet.

.PARAMETER InputObject
    Objects to include in the report body. Accepts pipeline input.

.PARAMETER To
    Recipient addresses.

.PARAMETER From
    Sender address.

.PARAMETER Subject
    Email subject.

.PARAMETER SmtpServer
    SMTP server host name.

.PARAMETER Port
    SMTP port. Default 25. Use 587 for authenticated submission.

.PARAMETER Credential
    Credentials for authenticated SMTP.

.PARAMETER UseSsl
    Enable TLS. Recommended for anything crossing a network you do not control.

.PARAMETER Attachment
    Files to attach.

.PARAMETER Introduction
    Text paragraph placed above the table.

.PARAMETER AttachAsCsv
    Also attach the data as a CSV.

.EXAMPLE
    .\Get-DiskSpaceReport.ps1 -LowSpaceOnly |
        .\Send-ReportEmail.ps1 -To ops@corp.com -From reports@corp.com `
            -Subject 'Low disk space' -SmtpServer smtp.corp.com

.EXAMPLE
    Get-Service | Where-Object Status -eq Stopped |
        .\Send-ReportEmail.ps1 -To me@corp.com -From me@corp.com -Subject 'Stopped services' `
            -SmtpServer smtp.corp.com -Port 587 -UseSsl -Credential (Get-Credential)

.NOTES
    Part of the PowerShell Tool Box. Store SMTP credentials with Export-Clixml rather than
    hard-coding them into a scheduled task.
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromPipeline)]$InputObject,

    [Parameter(Mandatory)][string[]]$To,
    [Parameter(Mandatory)][string]$From,
    [Parameter(Mandatory)][string]$Subject,
    [Parameter(Mandatory)][string]$SmtpServer,

    [int]$Port = 25,
    [System.Management.Automation.PSCredential]$Credential,
    [switch]$UseSsl,
    [string[]]$Attachment,
    [string]$Introduction,
    [switch]$AttachAsCsv
)

begin {
    $items = [System.Collections.Generic.List[object]]::new()
}

process {
    foreach ($item in $InputObject) { $items.Add($item) }
}

end {
    if ($items.Count -eq 0 -and -not $Attachment) {
        Write-Warning 'Nothing to send: no pipeline input and no attachments.'
        return
    }

    $style = @'
<style>
 body { font-family: Segoe UI, Arial, sans-serif; font-size: 14px; color: #222; }
 h2 { color: #0b5394; }
 table { border-collapse: collapse; margin-top: 12px; }
 th { background: #0b5394; color: #fff; text-align: left; padding: 6px 10px; }
 td { border-bottom: 1px solid #ddd; padding: 5px 10px; }
 tr:nth-child(even) td { background: #f6f8fa; }
 .meta { color: #777; font-size: 12px; margin-top: 20px; }
</style>
'@

    $bodyParts = [System.Collections.Generic.List[string]]::new()
    $bodyParts.Add("<h2>$([System.Net.WebUtility]::HtmlEncode($Subject))</h2>")
    if ($Introduction) {
        $bodyParts.Add("<p>$([System.Net.WebUtility]::HtmlEncode($Introduction))</p>")
    }

    if ($items.Count -gt 0) {
        $bodyParts.Add("<p>$($items.Count) row(s).</p>")
        $bodyParts.Add(($items | ConvertTo-Html -Fragment))
    }

    $bodyParts.Add("<p class='meta'>Generated $(Get-Date -Format 'yyyy-MM-dd HH:mm') on $env:COMPUTERNAME by $env:USERNAME.<br/>PowerShell Tool Box</p>")

    $html = ConvertTo-Html -Head $style -Body ($bodyParts -join "`n") | Out-String

    # --- Temporary CSV attachment ---
    $tempCsv = $null
    if ($AttachAsCsv -and $items.Count -gt 0) {
        $tempCsv = Join-Path $env:TEMP ("report-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        $items | Export-Csv -Path $tempCsv -NoTypeInformation
    }

    # --- Send ---
    $message = [System.Net.Mail.MailMessage]::new()
    $client  = [System.Net.Mail.SmtpClient]::new($SmtpServer, $Port)

    try {
        $message.From = [System.Net.Mail.MailAddress]::new($From)
        foreach ($recipient in $To) { $message.To.Add($recipient) }
        $message.Subject    = $Subject
        $message.Body       = $html
        $message.IsBodyHtml = $true

        foreach ($file in $Attachment) {
            if (Test-Path -LiteralPath $file) {
                $message.Attachments.Add([System.Net.Mail.Attachment]::new((Resolve-Path -LiteralPath $file).Path))
            }
            else { Write-Warning "Attachment not found: $file" }
        }
        if ($tempCsv) {
            $message.Attachments.Add([System.Net.Mail.Attachment]::new($tempCsv))
        }

        $client.EnableSsl = $UseSsl.IsPresent
        if ($Credential) {
            $client.Credentials = [System.Net.NetworkCredential]::new(
                $Credential.UserName, $Credential.GetNetworkCredential().Password)
        }
        else {
            $client.UseDefaultCredentials = $true
        }

        $client.Send($message)

        Write-Host "Report sent to $($To -join ', ') via $SmtpServer." -ForegroundColor Green

        [pscustomobject]@{
            Sent        = $true
            To          = ($To -join ', ')
            Subject     = $Subject
            RowCount    = $items.Count
            Attachments = @($Attachment).Count + $(if ($tempCsv) { 1 } else { 0 })
            SmtpServer  = "${SmtpServer}:${Port}"
            UsedSsl     = $UseSsl.IsPresent
            SentOn      = Get-Date
        }
    }
    catch {
        Write-Error "Failed to send the report: $($_.Exception.Message)"
        [pscustomobject]@{
            Sent = $false; To = ($To -join ', '); Subject = $Subject
            RowCount = $items.Count; Error = $_.Exception.Message; SentOn = Get-Date
        }
    }
    finally {
        # Dispose attachments before deleting the temp file, or the handle stays open.
        $message.Dispose()
        $client.Dispose()
        if ($tempCsv -and (Test-Path -LiteralPath $tempCsv)) {
            Remove-Item -LiteralPath $tempCsv -Force -ErrorAction SilentlyContinue
        }
    }
}
