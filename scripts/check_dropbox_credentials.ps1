$ErrorActionPreference = 'Stop'

function Get-Sha256Prefix([string]$Value) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Value.Trim())
        $hash = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hash)).Replace('-', '').Substring(0, 16).ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

Write-Host ''
Write-Host 'LosChaos Dropbox credential checker' -ForegroundColor Cyan
Write-Host 'This does not print or save your credentials. It prints only SHA-256 fingerprints.'
Write-Host ''

$appKey = Read-Host 'Dropbox App key'
$secureSecret = Read-Host 'Dropbox App secret (hidden)' -AsSecureString
$secureToken = Read-Host 'Dropbox refresh token (hidden)' -AsSecureString

function Convert-SecureStringToPlainText([System.Security.SecureString]$Value) {
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Value)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
    }
}

$appSecret = Convert-SecureStringToPlainText $secureSecret
$refreshToken = Convert-SecureStringToPlainText $secureToken

if ([string]::IsNullOrWhiteSpace($appKey) -or [string]::IsNullOrWhiteSpace($appSecret) -or [string]::IsNullOrWhiteSpace($refreshToken)) {
    throw 'All three values are required.'
}

Write-Host ''
Write-Host 'Local fingerprints (compare with the GitHub Actions log):' -ForegroundColor Cyan
Write-Host ('DROPBOX_APP_KEY: ' + (Get-Sha256Prefix $appKey))
Write-Host ('DROPBOX_APP_SECRET: ' + (Get-Sha256Prefix $appSecret))
Write-Host ('DROPBOX_REFRESH_TOKEN: ' + (Get-Sha256Prefix $refreshToken))

$basicValue = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($appKey.Trim() + ':' + $appSecret))
$headers = @{ Authorization = 'Basic ' + $basicValue }
$body = @{
    grant_type = 'refresh_token'
    refresh_token = $refreshToken.Trim()
}

Write-Host ''
Write-Host 'Testing the supplied values directly with Dropbox...'
try {
    $response = Invoke-RestMethod -Method Post -Uri 'https://api.dropboxapi.com/oauth2/token' -Headers $headers -Body $body -ContentType 'application/x-www-form-urlencoded'
    if ([string]::IsNullOrWhiteSpace($response.access_token)) {
        throw 'Dropbox returned no access token.'
    }
    Write-Host 'Dropbox verification: SUCCESS' -ForegroundColor Green
}
catch {
    $detail = $_.ErrorDetails.Message
    if ($detail -match 'invalid_grant') {
        Write-Host 'Dropbox verification: INVALID_GRANT' -ForegroundColor Red
    }
    elseif ($detail -match 'invalid_client') {
        Write-Host 'Dropbox verification: INVALID_CLIENT' -ForegroundColor Red
    }
    else {
        Write-Host 'Dropbox verification: FAILED (details hidden for safety)' -ForegroundColor Red
    }
}

$appSecret = $null
$refreshToken = $null
$secureSecret = $null
$secureToken = $null
$basicValue = $null
Write-Host ''
Write-Host 'Do not share the App secret or refresh token. Fingerprints alone are safe to compare.'
