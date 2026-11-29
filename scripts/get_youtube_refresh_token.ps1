$ErrorActionPreference = 'Stop'

function ConvertTo-Base64Url([byte[]]$Bytes) {
    return [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+','-').Replace('/','_')
}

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

$expectedChannelId = 'UCTxrP7_dq1Rcx26SuGCgElA'
$scope = 'https://www.googleapis.com/auth/youtube.upload https://www.googleapis.com/auth/youtube.readonly'

Write-Host ''
Write-Host 'LosChaos YouTube connection setup' -ForegroundColor Cyan
Write-Host 'This will verify that the Google account controls the LosChaos YouTube channel.'
Write-Host ''

$clientId = Read-Host 'Google OAuth Desktop client ID'
if ([string]::IsNullOrWhiteSpace($clientId)) {
    throw 'Google OAuth client ID is required.'
}

$secureClientSecret = Read-Host 'Google OAuth client secret (input hidden)' -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureClientSecret)
$clientSecret = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)

if ([string]::IsNullOrWhiteSpace($clientSecret)) {
    throw 'Google OAuth client secret is required.'
}

# Google Desktop OAuth uses a loopback redirect. Reserve a free local port.
$tcp = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
$tcp.Start()
$port = $tcp.LocalEndpoint.Port
$tcp.Stop()

$redirectUri = 'http://127.0.0.1:' + $port
$listenerPrefix = $redirectUri + '/'

# Generate PKCE verifier/challenge and an OAuth state value.
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
$randomBytes = New-Object byte[] 48
$rng.GetBytes($randomBytes)
$stateBytes = New-Object byte[] 32
$rng.GetBytes($stateBytes)
$rng.Dispose()

$codeVerifier = ConvertTo-Base64Url $randomBytes
$oauthState = ConvertTo-Base64Url $stateBytes

$sha = [System.Security.Cryptography.SHA256]::Create()
$challengeBytes = $sha.ComputeHash([System.Text.Encoding]::ASCII.GetBytes($codeVerifier))
$sha.Dispose()
$codeChallenge = ConvertTo-Base64Url $challengeBytes

$params = @{
    client_id = $clientId.Trim()
    redirect_uri = $redirectUri
    response_type = 'code'
    scope = $scope
    access_type = 'offline'
    prompt = 'consent'
    include_granted_scopes = 'true'
    state = $oauthState
    code_challenge = $codeChallenge
    code_challenge_method = 'S256'
}
$query = ($params.Keys | ForEach-Object {
    [uri]::EscapeDataString($_) + '=' + [uri]::EscapeDataString([string]$params[$_])
}) -join '&'
$authorizeUrl = 'https://accounts.google.com/o/oauth2/v2/auth?' + $query

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add($listenerPrefix)
try {
    $listener.Start()
}
catch {
    throw 'Could not start the local Google OAuth callback listener. Close security software or another process using the selected port and retry.'
}

Write-Host ''
Write-Host 'Opening Google authorization in your browser...' -ForegroundColor Yellow
Write-Host 'Choose the Google account or Brand Account that owns LosChaos.'
Start-Process -FilePath $authorizeUrl
Write-Host 'Waiting for Google to return to this PowerShell window...'

try {
    $context = $listener.GetContext()
    $authCode = $context.Request.QueryString['code']
    $oauthError = $context.Request.QueryString['error']
    $returnedState = $context.Request.QueryString['state']

    $html = '<html><body style="font-family:Arial;padding:40px"><h2>Google authorization received</h2><p>Return to PowerShell to finish checking the LosChaos channel.</p></body></html>'
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
    $context.Response.ContentType = 'text/html; charset=utf-8'
    $context.Response.ContentLength64 = $bytes.Length
    $context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $context.Response.OutputStream.Close()

    if ($oauthError) {
        throw ('Google authorization failed: ' + $oauthError)
    }
    if ($returnedState -ne $oauthState) {
        throw 'Google OAuth state did not match. Do not continue; run the helper again.'
    }
    if ([string]::IsNullOrWhiteSpace($authCode)) {
        throw 'Google did not return an authorization code.'
    }
}
finally {
    $listener.Stop()
    $listener.Close()
}

$tokenBody = @{
    code = $authCode
    client_id = $clientId.Trim()
    client_secret = $clientSecret
    redirect_uri = $redirectUri
    grant_type = 'authorization_code'
    code_verifier = $codeVerifier
}

Write-Host ''
Write-Host 'Exchanging the authorization code...'
$tokenResponse = Invoke-RestMethod -Method Post -Uri 'https://oauth2.googleapis.com/token' -Body $tokenBody -ContentType 'application/x-www-form-urlencoded'

if ([string]::IsNullOrWhiteSpace($tokenResponse.refresh_token)) {
    throw 'Google did not return a refresh token. Run the consent flow again and ensure offline access was granted.'
}

$verifyBody = @{
    client_id = $clientId.Trim()
    client_secret = $clientSecret
    refresh_token = $tokenResponse.refresh_token
    grant_type = 'refresh_token'
}

Write-Host 'Verifying the refresh token...'
$verified = Invoke-RestMethod -Method Post -Uri 'https://oauth2.googleapis.com/token' -Body $verifyBody -ContentType 'application/x-www-form-urlencoded'
if ([string]::IsNullOrWhiteSpace($verified.access_token)) {
    throw 'Google refresh-token verification returned no access token.'
}

$headers = @{ Authorization = 'Bearer ' + $verified.access_token }
$channelUrl = 'https://www.googleapis.com/youtube/v3/channels?part=id,snippet&mine=true'
$channelResponse = Invoke-RestMethod -Method Get -Uri $channelUrl -Headers $headers
$matches = @($channelResponse.items | Where-Object { $_.id -eq $expectedChannelId })

if ($matches.Count -eq 0) {
    $found = @($channelResponse.items | ForEach-Object {
        ([string]$_.snippet.title) + ' (' + ([string]$_.id) + ')'
    }) -join ', '
    throw ('Wrong Google channel authorized. Expected LosChaos channel ID ' + $expectedChannelId + '. Found: ' + $found + '. Do not save this token. Re-run using the Google account/Brand Account that owns LosChaos.')
}

Write-Host ''
Write-Host 'SUCCESS - Google verified the LosChaos channel.' -ForegroundColor Green
Write-Host ('Channel: ' + $matches[0].snippet.title)
Write-Host ('Channel ID: ' + $matches[0].id)
Write-Host ('Client ID SHA-256 prefix: ' + (Get-Sha256Prefix $clientId))
Write-Host ('Client secret SHA-256 prefix: ' + (Get-Sha256Prefix $clientSecret))
Write-Host ('Refresh token SHA-256 prefix: ' + (Get-Sha256Prefix $tokenResponse.refresh_token))
Write-Host ''
Write-Host 'Copy the refresh token below into GitHub secret YOUTUBE_REFRESH_TOKEN.'
Write-Host 'Do not send this token to anyone or paste it into ChatGPT.'
Write-Host ''
Write-Host $tokenResponse.refresh_token
Write-Host ''
Write-Host 'Save the same Desktop client ID and client secret in the other two GitHub secrets.'
