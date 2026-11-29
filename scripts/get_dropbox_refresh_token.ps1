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

function Get-SafeHttpError([System.Management.Automation.ErrorRecord]$Record) {
    $response = $Record.Exception.Response
    if ($null -eq $response) { return 'No HTTP response details were returned.' }
    try {
        $stream = $response.GetResponseStream()
        if ($null -eq $stream) { return 'No response body was returned.' }
        $reader = New-Object System.IO.StreamReader($stream)
        try { $body = $reader.ReadToEnd() } finally { $reader.Dispose() }
        $parsed = $body | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($parsed.error -or $parsed.error_description) {
            return ('Dropbox error: ' + [string]$parsed.error + ' - ' + [string]$parsed.error_description)
        }
        return 'Dropbox returned an HTTP error, but no safe error description was available.'
    }
    catch {
        return 'Could not read Dropbox error details.'
    }
}

Write-Host ''
Write-Host 'LosChaos Dropbox connection setup' -ForegroundColor Cyan
Write-Host 'This creates and verifies one refresh token for GitHub Actions.'
Write-Host 'Do not approve the app again after this succeeds unless you intend to replace the token.'
Write-Host ''

$appKey = Read-Host 'Dropbox App key'
if ([string]::IsNullOrWhiteSpace($appKey)) {
    throw 'Dropbox App key is required.'
}

$secureSecret = Read-Host 'Dropbox App secret (input hidden)' -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureSecret)
$appSecret = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)

if ([string]::IsNullOrWhiteSpace($appSecret)) {
    throw 'Dropbox App secret is required.'
}

$scope = 'files.metadata.read files.content.read files.content.write'
$encodedScope = [uri]::EscapeDataString($scope)
$encodedKey = [uri]::EscapeDataString($appKey.Trim())
$authorizeUrl = 'https://www.dropbox.com/oauth2/authorize?client_id=' + $encodedKey + '&response_type=code&token_access_type=offline&scope=' + $encodedScope

Write-Host ''
Write-Host 'A Dropbox browser page will open. Sign in to the Dropbox account containing /Readyto Publish.'
Start-Process -FilePath $authorizeUrl

Write-Host ''
$code = Read-Host 'Paste the authorization code displayed by Dropbox'
if ([string]::IsNullOrWhiteSpace($code)) {
    throw 'Authorization code is required.'
}

$basicValue = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($appKey.Trim() + ':' + $appSecret))
$headers = @{ Authorization = 'Basic ' + $basicValue }

$authorizationBody = @{
    code = $code.Trim()
    grant_type = 'authorization_code'
}

Write-Host ''
Write-Host 'Exchanging the authorization code...'
try {
    $tokenResponse = Invoke-RestMethod -Method Post -Uri 'https://api.dropboxapi.com/oauth2/token' -Headers $headers -Body $authorizationBody -ContentType 'application/x-www-form-urlencoded'
}
catch {
    throw ('Authorization-code exchange failed. ' + (Get-SafeHttpError $_))
}

if ([string]::IsNullOrWhiteSpace($tokenResponse.refresh_token)) {
    throw 'Dropbox did not return a refresh token. Make sure the authorization URL included token_access_type=offline.'
}

$verificationBody = @{
    grant_type = 'refresh_token'
    refresh_token = $tokenResponse.refresh_token
}

Write-Host 'Verifying the new refresh token with Dropbox...'
try {
    $verification = Invoke-RestMethod -Method Post -Uri 'https://api.dropboxapi.com/oauth2/token' -Headers $headers -Body $verificationBody -ContentType 'application/x-www-form-urlencoded'
}
catch {
    throw ('Refresh-token verification failed. Do not save this token in GitHub. ' + (Get-SafeHttpError $_))
}

if ([string]::IsNullOrWhiteSpace($verification.access_token)) {
    throw 'Dropbox refresh-token verification returned no access token. Do not save this token in GitHub.'
}

Write-Host ''
Write-Host 'SUCCESS - Dropbox verified the newly generated refresh token.' -ForegroundColor Green
Write-Host ('App key SHA-256 prefix: ' + (Get-Sha256Prefix $appKey))
Write-Host ('App secret SHA-256 prefix: ' + (Get-Sha256Prefix $appSecret))
Write-Host ('Refresh token SHA-256 prefix: ' + (Get-Sha256Prefix $tokenResponse.refresh_token))
Write-Host ''
Write-Host 'Copy the refresh token below into GitHub secret DROPBOX_REFRESH_TOKEN.'
Write-Host 'Use the exact same App key and App secret in the other two GitHub secrets.'
Write-Host 'Do not send any credential to anyone or paste it into ChatGPT.'
Write-Host ''
Write-Host $tokenResponse.refresh_token
