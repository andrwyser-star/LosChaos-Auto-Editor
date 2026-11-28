#!/usr/bin/env bash
# LosChaos Dropbox OAuth refresh-token helper.
# Run locally once. Never paste the printed token into chat or commit it.

set -euo pipefail

echo
echo "LosChaos Dropbox connection setup"
echo "This creates a refresh token for GitHub Actions."
echo

read -r -p "Dropbox App key: " APP_KEY
if [[ -z "\${APP_KEY// }" ]]; then
  echo "App key is required." >&2
  exit 1
fi

read -r -s -p "Dropbox App secret (hidden): " APP_SECRET
echo
if [[ -z "\${APP_SECRET// }" ]]; then
  echo "App secret is required." >&2
  exit 1
fi

AUTH_URL="https://www.dropbox.com/oauth2/authorize?client_id=\${APP_KEY}&response_type=code&token_access_type=offline&scope=files.metadata.read%20files.content.read%20files.content.write"

echo
echo "Opening Dropbox. Sign in to the Dropbox account that contains /Readyto Publish."
if command -v xdg-open >/dev/null 2>&1; then
  xdg-open "$AUTH_URL" >/dev/null 2>&1 || true
elif command -v open >/dev/null 2>&1; then
  open "$AUTH_URL" >/dev/null 2>&1 || true
else
  echo "$AUTH_URL"
fi

echo
read -r -p "After approving access, paste the authorization code shown by Dropbox: " AUTH_CODE
if [[ -z "\${AUTH_CODE// }" ]]; then
  echo "Authorization code is required." >&2
  exit 1
fi

TOKEN_JSON=$(curl --fail --silent --show-error \
  --user "$APP_KEY:$APP_SECRET" \
  --request POST \
  --data-urlencode "code=$AUTH_CODE" \
  --data-urlencode "grant_type=authorization_code" \
  "https://api.dropboxapi.com/oauth2/token")

if ! command -v python3 >/dev/null 2>&1; then
  echo "Python 3 is needed only to read the returned JSON. Install python3 and run this script again." >&2
  exit 1
fi

REFRESH_TOKEN=$(printf '%s' "$TOKEN_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("refresh_token", ""))')
if [[ -z "\${REFRESH_TOKEN// }" ]]; then
  echo "Dropbox did not return a refresh token. Check offline access and app permissions." >&2
  exit 1
fi

echo
echo "SUCCESS — copy this value into the GitHub secret DROPBOX_REFRESH_TOKEN."
echo "Do not send it to anyone or paste it into ChatGPT."
echo
printf '%s\n' "$REFRESH_TOKEN"
echo
echo "Also save the App key and App secret as their own GitHub repository secrets."
