<#
.SYNOPSIS
    Sends an email with optional attachment via SMTP.
.DESCRIPTION
    A reusable email-sending function for alerts, reports, and notifications.
.PARAMETER To
    Recipient email address(es).
.PARAMETER Subject
    Email subject line.
.PARAMETER Body
    Email body text.
.PARAMETER SmtpServer
    SMTP server hostname.
.PARAMETER From
    Sender email address.
.PARAMETER Attachment
    Optional file path to attach.
.PARAMETER UseSSL
    Use SSL for the SMTP connection.
.EXAMPLE
    .\48-Send-EmailReport.ps1 -To "admin@contoso.com" -Subject "Daily Report" -Body "See attached." -SmtpServer "smtp.contoso.com" -From "alerts@contoso.com" -Attachment "C:\report.csv"
#>

param(
    [Parameter(Mandatory)]
    [string[]]$To,

    [Parameter(Mandatory)]
    [string]$Subject,

    [Parameter(Mandatory)]
    [string]$Body,

    [Parameter(Mandatory)]
    [string]$SmtpServer,

    [Parameter(Mandatory)]
    [string]$From,

    [string]$Attachment,
    [int]$Port = 25,
    [switch]$UseSSL
)

$mailParams = @{
    To         = $To
    From       = $From
    Subject    = $Subject
    Body       = $Body
    SmtpServer = $SmtpServer
    Port       = $Port
    BodyAsHtml = $false
}

if ($UseSSL) { $mailParams.UseSsl = $true }
if ($Attachment -and (Test-Path $Attachment)) {
    $mailParams.Attachments = $Attachment
}

try {
    Send-MailMessage @mailParams -ErrorAction Stop
    Write-Host "Email sent successfully to: $($To -join ', ')" -ForegroundColor Green
}
catch {
    Write-Error "Failed to send email: $_"
}
