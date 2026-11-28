#!/usr/bin/env python3
"""Interactive one-time Dropbox OAuth helper. Run locally; never commit its output."""
import getpass
import json
import urllib.parse
import webbrowser
import requests

SCOPES = "files.metadata.read files.content.read files.content.write"

def main():
    app_key = input("Dropbox app key: ").strip()
    app_secret = getpass.getpass("Dropbox app secret (hidden): ").strip()
    if not app_key or not app_secret:
        raise SystemExit("App key and secret are required.")

    params = {
        "client_id": app_key,
        "response_type": "code",
        "token_access_type": "offline",
        "scope": SCOPES,
    }
    url = "https://www.dropbox.com/oauth2/authorize?" + urllib.parse.urlencode(params)
    print("\nOpening Dropbox authorization in your browser...")
    print("If it does not open, visit this URL:\n" + url + "\n")
    webbrowser.open(url)
    code = getpass.getpass("Paste the authorization code from Dropbox (input hidden): ").strip()
    if not code:
        raise SystemExit("No authorization code supplied.")

    response = requests.post(
        "https://api.dropboxapi.com/oauth2/token",
        data={"code": code, "grant_type": "authorization_code"},
        auth=(app_key, app_secret),
        timeout=30,
    )
    response.raise_for_status()
    token_data = response.json()
    refresh_token = token_data.get("refresh_token")
    if not refresh_token:
        raise SystemExit("Dropbox did not return a refresh token. Re-authorize with token_access_type=offline.")
    print("\nDropbox refresh token (add this as GitHub secret DROPBOX_REFRESH_TOKEN):\n")
    print(refresh_token)
    print("\nDo not share or commit this token.")

if __name__ == "__main__":
    main()
