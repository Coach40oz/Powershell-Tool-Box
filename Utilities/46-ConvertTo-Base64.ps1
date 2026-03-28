<#
.SYNOPSIS
    Encodes or decodes text/files to/from Base64.
.DESCRIPTION
    Useful for encoding credentials, certificates, or data for APIs and configuration files.
.PARAMETER Text
    Text string to encode.
.PARAMETER FilePath
    File to encode to Base64.
.PARAMETER Decode
    Base64 string to decode back to plain text.
.EXAMPLE
    .\46-ConvertTo-Base64.ps1 -Text "Hello World"
    .\46-ConvertTo-Base64.ps1 -Decode "SGVsbG8gV29ybGQ="
    .\46-ConvertTo-Base64.ps1 -FilePath "C:\cert.pfx"
#>

param(
    [Parameter(ParameterSetName='Encode')]
    [string]$Text,

    [Parameter(ParameterSetName='File')]
    [string]$FilePath,

    [Parameter(ParameterSetName='Decode')]
    [string]$Decode
)

if ($Text) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $encoded = [Convert]::ToBase64String($bytes)
    Write-Host "Encoded:" -ForegroundColor Cyan
    Write-Output $encoded
}
elseif ($FilePath) {
    if (-not (Test-Path $FilePath)) {
        Write-Error "File not found: $FilePath"
        return
    }
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    $encoded = [Convert]::ToBase64String($bytes)
    Write-Host "Encoded ($FilePath):" -ForegroundColor Cyan
    Write-Output $encoded
}
elseif ($Decode) {
    $bytes = [Convert]::FromBase64String($Decode)
    $decoded = [System.Text.Encoding]::UTF8.GetString($bytes)
    Write-Host "Decoded:" -ForegroundColor Cyan
    Write-Output $decoded
}
