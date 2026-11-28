$ErrorActionPreference = 'Stop'

Write-Host ''
Write-Host 'LosChaos Dropbox connection setup' -ForegroundColor Cyan
Write-Host 'This creates a refresh token for GitHub Actions.'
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
Write-Host 'A Dropbox browser page will open. Sign in to the Dropbox account that has your Readyto Publish folder.'
Start-Process -FilePath $authorizeUrl

Write-Host ''
$code = Read-Host 'Paste the authorization code displayed by Dropbox'
if ([string]::IsNullOrWhiteSpace($code)) {
    throw 'Authorization code is required.'
}

$basicValue = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($appKey.Trim() + ':' + $appSecret))
$headers = @{ Authorization = 'Basic ' + $basicValue }
$body = @{
    code = $code.Trim()
    grant_type = 'authorization_code'
}

Write-Host ''
Write-Host 'Exchanging the authorization code for a refresh token...'

$tokenResponse = Invoke-RestMethod -Method Post -Uri 'https://api.dropboxapi.com/oauth2/token' -Headers $headers -Body $body -ContentType 'application/x-www-form-urlencoded'

if ([string]::IsNullOrWhiteSpace($tokenResponse.refresh_token)) {
    throw 'Dropbox did not return a refresh token. Check the app settings and make sure offline access was requested.'
}

Write-Host ''
Write-Host 'SUCCESS. Copy the value below into GitHub secret DROPBOX_REFRESH_TOKEN.' -ForegroundColor Green
Write-Host 'Do not send this token to anyone or paste it into ChatGPT.'
Write-Host ''
Write-Host $tokenResponse.refresh_token
Write-Host ''
Write-Host 'Also save the App key and App secret as their separate GitHub secrets.'
