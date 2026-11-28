# LosChaos Dropbox OAuth refresh-token helper
# Run locally on Windows. Never upload this script's output to chat or commit it.

$ErrorActionPreference = "Stop"

Write-Host ""
Write-Host "LosChaos Dropbox connection setup" -ForegroundColor Cyan
Write-Host "This creates a refresh token for GitHub Actions."
Write-Host "The token stays on this computer unless you copy it into GitHub Secrets."
Write-Host ""

$appKey = Read-Host "Paste your Dropbox App key"
if ([string]::IsNullOrWhiteSpace($appKey)) {
    throw "Dropbox App key is required."
}

$secureSecret = Read-Host "Paste your Dropbox App secret (input hidden)" -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureSecret)
try {
    $appSecret = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
}
finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
}

if ([string]::IsNullOrWhiteSpace($appSecret)) {
    throw "Dropbox App secret is required."
}

$scope = "files.metadata.read files.content.read files.content.write"
$query = "client_id=$([uri]::EscapeDataString($appKey))&response_type=code&token_access_type=offline&scope=$([uri]::EscapeDataString($scope))"
$authorizeUrl = "https://www.dropbox.com/oauth2/authorize?$query"

Write-Host ""
Write-Host "Opening Dropbox authorization. Sign in to the Dropbox account containing /Readyto Publish." -ForegroundColor Yellow
Start-Process $authorizeUrl

Write-Host ""
$code = Read-Host "After approving access, copy the authorization code Dropbox shows and paste it here"
if ([string]::IsNullOrWhiteSpace($code)) {
    throw "Authorization code is required."
}

$basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("$($appKey):$($appSecret)"))
$headers = @{ Authorization = "Basic $basic" }
$body = @{
    code = $code.Trim()
    grant_type = "authorization_code"
}
$request = @{
    Method = "Post"
    Uri = "https://api.dropboxapi.com/oauth2/token"
    Headers = $headers
    Body = $body
    ContentType = "application/x-www-form-urlencoded"
}

try {
    $tokenResponse = Invoke-RestMethod @request

    if ([string]::IsNullOrWhiteSpace($tokenResponse.refresh_token)) {
        throw "Dropbox did not return a refresh token. Check that offline access was requested, then try again."
    }

    Write-Host ""
    Write-Host "SUCCESS — copy the value below into the GitHub secret DROPBOX_REFRESH_TOKEN." -ForegroundColor Green
    Write-Host "Do not send it to anyone or paste it into ChatGPT."
    Write-Host ""
    Write-Host $tokenResponse.refresh_token
    Write-Host ""
    Write-Host "The App key and App secret are separate values. Add those as their own GitHub secrets too."
}
catch {
    Write-Host ""
    Write-Host "Dropbox authorization failed. Check the App key/secret, app permissions and authorization code." -ForegroundColor Red
    throw
}
finally {
    $appSecret = $null
    $secureSecret = $null
    $basic = $null
}
