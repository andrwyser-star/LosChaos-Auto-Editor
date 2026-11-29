# LosChaos Auto Editor

Private GitHub Actions + FFmpeg worker for the LosChaos Dropbox-to-YouTube Shorts pipeline.

## What it does

- Checks Dropbox `/Readyto Publish` hourly and processes up to 3 new clips per run.
- Downloads new video files directly in the GitHub-hosted runner (no home PC or VPS).
- Keeps the raw originals untouched.
- Converts clips into a 1080x1920, 30 fps vertical MP4 using a fit-on-blurred-background layout, so wide gameplay is not aggressively center-cropped.
- Adds a subtle `LOSCHAOS` watermark.
- Re-encodes audio/video and strips container metadata and chapters from the processed copy.
- Checks duration, dimensions, frame rate, streams, watermark presence by export configuration, and file size.
- Uploads the processed MP4 to Dropbox `/Processed`.
- Optionally schedules up to 3 processed Shorts per day on YouTube when publishing credentials are configured and `AUTO_PUBLISH=true`.
- Stores processing state in Dropbox `/AutomationState/processed.json` to avoid processing the same Dropbox revision repeatedly.

## Important editorial limits

This is a deterministic FFmpeg editor, not a human editor or a semantic AI video-understanding system. It does **not** decide which moment is funniest or most exciting, invent a hook, cut around dialogue, transcribe speech, or create subtitles. It preserves the complete source clip. Clips longer than the configured Shorts limit are sent to `/Failed` with an explanation instead of being arbitrarily cut.

The initial configuration supports clips up to 180 seconds. It uses a blurred background plus a fitted foreground for safe 9:16 reframing. It does not claim AI super-resolution.

## One-time setup

### 1. Dropbox app and refresh token

Create an app in the [Dropbox App Console](https://www.dropbox.com/developers/apps):

- Choose **Scoped access** and **Full Dropbox** access.
- Enable `files.metadata.read`, `files.content.read`, and `files.content.write`.
- Copy the app key and app secret.
- **Windows:** download [`scripts/get_dropbox_refresh_token.ps1`](scripts/get_dropbox_refresh_token.ps1), right-click it and choose **Run with PowerShell**. It asks for the App key and App secret, opens Dropbox authorization, then displays the refresh token.
- **Linux:** download [`scripts/get_dropbox_refresh_token.sh`](scripts/get_dropbox_refresh_token.sh), open a terminal in its download folder, and run `bash get_dropbox_refresh_token.sh`. It asks for the App key and App secret, opens Dropbox authorization, then displays the refresh token.

Copy the refresh token directly into GitHub secret `DROPBOX_REFRESH_TOKEN`. Never paste it into ChatGPT.

Do not commit app secrets or tokens into this repository.

### 2. YouTube API OAuth

For automatic YouTube publishing:

- In [Google Cloud Console](https://console.cloud.google.com/), create/select a project and enable **YouTube Data API v3**.
- Configure the OAuth consent screen for your account and create an **OAuth Client ID** of type **Desktop app**. The helper requests upload and read-only access so it can verify the authorized channel is LosChaos before saving a token.
- Downloading the client JSON is not required; copy the client ID and client secret.
- **Windows:** download [`scripts/get_youtube_refresh_token.ps1`](scripts/get_youtube_refresh_token.ps1), then run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\get_youtube_refresh_token.ps1"`. Enter the Desktop client ID and secret. The script opens Google authorization, uses a random local loopback port with PKCE, verifies the returned channel ID is exactly `UCTxrP7_dq1Rcx26SuGCgElA`, and prints the refresh token only after that check succeeds.
- Alternatively, install `py -m pip install -r requirements.txt -r requirements-youtube.txt` and run `py scripts/get_youtube_refresh_token.py`.
- Complete the Google consent flow and copy the refresh token it prints. Add your Google account as a test user if the OAuth audience is External and in Testing.
- Important for long-running automation: Google states that external OAuth apps left in Testing issue refresh tokens that expire after 7 days for scopes like YouTube upload. For unattended long-term operation, set the consent screen publishing status to **In production** and complete any verification steps Google requires. Otherwise expect to re-authorize weekly.

YouTube's API revision history dated November 2, 2026 says uploads from unverified API projects are no longer restricted to private viewing mode. Check the current quota/compliance guidance for your project before enabling publishing.

### 3. Add GitHub Actions secrets

Open this private repository → **Settings → Secrets and variables → Actions** → **New repository secret**. Add:

| Secret | Value |
|---|---|
| `DROPBOX_APP_KEY` | Dropbox app key |
| `DROPBOX_APP_SECRET` | Dropbox app secret |
| `DROPBOX_REFRESH_TOKEN` | Dropbox OAuth refresh token |
| `YOUTUBE_CLIENT_ID` | Google OAuth desktop client ID |
| `YOUTUBE_CLIENT_SECRET` | Google OAuth desktop client secret |
| `YOUTUBE_REFRESH_TOKEN` | Google OAuth refresh token |

For the first test, add only the three Dropbox secrets. Keep YouTube credentials unset; the worker will process and save the MP4 to Dropbox `/Processed` without publishing.

After checking the first processed file, complete the YouTube OAuth setup, verify the helper reports the exact LosChaos channel ID, add the three YouTube secrets and then set repository variable `AUTO_PUBLISH=true` to enable automatic scheduling. This is the publishing switch. The workflow itself remains off for publishing until this variable is changed.

### 4. Run a test

Until Dropbox credentials are configured, this workflow is manual-only so it does not burn runner minutes on repeated authentication failures. Once the secrets are added and the first manual test succeeds, the hourly `schedule` trigger is enabled in `.github/workflows/dropbox-clip-pipeline.yml` (cron `53 * * * *` UTC, approximately minute 23 each hour in India).

Open **Actions → LosChaos Dropbox Clip Pipeline → Run workflow**. The first run creates `/Processed`, `/Failed`, and `/AutomationState` in Dropbox as needed.

After the hourly `schedule` trigger is enabled, GitHub scheduled jobs may start late during busy periods; hourly means periodic polling, not instant event delivery.

## Publishing behavior

- YouTube title uses descriptive words from the source filename when present; opaque filenames receive a generic GTA V title. Description and tags are conservative defaults. The free FFmpeg worker does not visually understand the gameplay scene, create scene-specific hooks, or generate speech captions.
- Before any upload, the worker verifies that Google OAuth controls LosChaos channel ID `UCTxrP7_dq1Rcx26SuGCgElA`. A different channel stops the upload.
- Videos are scheduled privately into up to three daily slots (initially 10:00 AM, 2:00 PM and 6:00 PM Asia/Kolkata), with at least four hours between posts and a maximum of three per local calendar day. Slots are selected from Metricool YouTube best-time scores and refreshed daily by the LosChaos Growth Manager.
- The state file tracks scheduled video IDs and reserved slots to prevent the worker from scheduling its own duplicate.
- The daily Growth Manager copies upcoming YouTube posts from the Metricool calendar into `config/schedule_profiles.json` as blocked slots. The worker also reserves and counts its own scheduled uploads in Dropbox `/AutomationState/processed.json`. Direct YouTube Studio posts not visible in Metricool are not automatically detected.
- Publishing errors are recorded in the state file and the processed video remains in Dropbox.
- Existing ChatGPT/Metricool growth and audit tasks remain separate from this GitHub Actions worker.

## GitHub Actions allowance

GitHub Free currently includes 2,000 standard Linux runner minutes per month for private repositories (check the current billing page because allowances and billing rules can change). An hourly poll is about 720 workflow jobs per 30-day month. GitHub rounds billable private-repository jobs up to the next minute, so the polling baseline is roughly 720 included minutes before any run that lasts longer than a minute and before other Actions workflows on the account. The workflow uses one hourly GitHub-hosted job and installs FFmpeg on its temporary runner. Billable time for private-repository jobs is rounded up to the next minute, so the 24 daily polling runs use at least about 720 included minutes in a 30-day month before longer processing jobs are counted. Monitor **Settings → Billing and licensing → Actions** and set a spending budget / disable paid overages so the worker cannot create unexpected charges. GitHub schedule runs are best-effort and may be delayed or dropped during high load.

## Folder layout

```
/Readyto Publish/       raw user uploads (never modified)
/Processed/             processed MP4s
/Failed/                diagnostic text for files that failed validation
/AutomationState/       processed.json state ledger

Repository `config/schedule_profiles.json` stores Metricool-derived posting slots and upcoming calendar blocks.
```

## Security

- Never commit credentials, OAuth tokens, private video files, or Dropbox download URLs.
- Keep this repository private.
- Rotate any credential that is accidentally exposed.
- Use GitHub repository Actions secrets for credentials.
- The workflow only runs code from the default branch; protect access to this private repository.
