$ErrorActionPreference = 'Stop'

Write-Host ''
Write-Host 'LosChaos Dropbox connection setup' -ForegroundColor Cyan
Write-Host 'This creates and verifies a refresh token for GitHub Actions.'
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

$authorizationBody = @{
    code = $code.Trim()
    grant_type = 'authorization_code'
}

Write-Host ''
Write-Host 'Exchanging the authorization code...'
$tokenResponse = Invoke-RestMethod -Method Post -Uri 'https://api.dropboxapi.com/oauth2/token' -Headers $headers -Body $authorizationBody -ContentType 'application/x-www-form-urlencoded'

if ([string]::IsNullOrWhiteSpace($tokenResponse.refresh_token)) {
    throw 'Dropbox did not return a refresh token. Check the app settings and make sure offline access was requested.'
}

# Verify the refresh token immediately with the same App key and App secret.
$verificationBody = @{
    grant_type = 'refresh_token'
    refresh_token = $tokenResponse.refresh_token
}

Write-Host 'Verifying the new refresh token with Dropbox...'
try {
    $verification = Invoke-RestMethod -Method Post -Uri 'https://api.dropboxapi.com/oauth2/token' -Headers $headers -Body $verificationBody -ContentType 'application/x-www-form-urlencoded'
}
catch {
    throw 'Dropbox issued a token but rejected its refresh test. Do not save this token in GitHub. Check that the App key, App secret and Dropbox app authorization all belong together.'
}

if ([string]::IsNullOrWhiteSpace($verification.access_token)) {
    throw 'Dropbox refresh-token verification did not return an access token. Do not save this token in GitHub.'
}

Write-Host ''
Write-Host 'SUCCESS - the new refresh token has been verified by Dropbox.' -ForegroundColor Green
Write-Host 'Copy the value below into GitHub secret DROPBOX_REFRESH_TOKEN.'
Write-Host 'Do not send this token to anyone or paste it into ChatGPT.'
Write-Host ''
Write-Host $tokenResponse.refresh_token
Write-Host ''
Write-Host 'IMPORTANT: Use the same App key and App secret you entered here in the two other GitHub secrets.'
