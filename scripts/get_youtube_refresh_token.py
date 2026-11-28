#!/usr/bin/env python3
"""Interactive one-time Google OAuth helper for YouTube Data API uploads."""
import getpass
from google_auth_oauthlib.flow import InstalledAppFlow

SCOPES = ["https://www.googleapis.com/auth/youtube.upload"]

def main():
    client_id = input("Google OAuth Desktop client ID: ").strip()
    client_secret = getpass.getpass("Google OAuth client secret (hidden): ").strip()
    if not client_id or not client_secret:
        raise SystemExit("Client ID and secret are required.")

    config = {
        "installed": {
            "client_id": client_id,
            "client_secret": client_secret,
            "auth_uri": "https://accounts.google.com/o/oauth2/auth",
            "token_uri": "https://oauth2.googleapis.com/token",
            "redirect_uris": ["http://localhost"],
        }
    }
    flow = InstalledAppFlow.from_client_config(config, SCOPES)
    credentials = flow.run_local_server(
        host="localhost",
        port=0,
        access_type="offline",
        prompt="consent",
        authorization_prompt_message="Open this URL to authorize YouTube upload access: {url}",
        success_message="YouTube authorization completed. You may close this browser tab.",
    )
    if not credentials.refresh_token:
        raise SystemExit("No refresh token returned. Revoke this app's access in Google Account settings and run again with prompt=consent.")
    print("\nYouTube refresh token (add this as GitHub secret YOUTUBE_REFRESH_TOKEN):\n")
    print(credentials.refresh_token)
    print("\nDo not share or commit this token.")

if __name__ == "__main__":
    main()
