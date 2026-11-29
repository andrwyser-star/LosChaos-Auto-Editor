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

### 2. YouTube API OAuth (project account may differ from channel account)

**Two-account setup is supported:**

- **Cloud/project account:** The Google account that can create and own the Google Cloud project and OAuth client. This can be a different Google account from the one that owns LosChaos.
- **YouTube/channel account:** The Google account that actually owns and controls the LosChaos YouTube channel. This account must complete the OAuth consent. The worker verifies channel ID `UCTxrP7_dq1Rcx26SuGCgElA` before any upload.

When the Cloud project is created using a different Google account:

1. In Google Cloud Console, create/select the project and enable **YouTube Data API v3**.
2. Configure the OAuth audience as **External** (not Personal mode). Personal mode only lets the project creator authorize, so it is unsuitable when the project owner and YouTube channel account differ.
3. Add the **YouTube/channel account email** under **Test users** while the app is in Testing.
4. Create an OAuth Client ID of type **Desktop app**.
5. Install the helper dependencies locally:
   `python -m pip install -r requirements-youtube.txt`
6. Run `python scripts/get_youtube_refresh_token.py`.
7. When the browser opens, sign in using the **YouTube/channel account**, not merely the Cloud project owner. Approve the requested upload and read-only scopes. The helper checks that the authorized channel is exactly LosChaos and will refuse to print a token if the channel ID does not match.

If the YouTube channel is a Brand Account, use the Google account that owns/manages the Brand Account through API-compatible Brand Account access. YouTube's newer Studio channel-permission roles cannot manage channels through YouTube APIs; the primary owner account is the safest authorization identity. Do not share Google passwords.

**Long-term token warning:** For an External OAuth app in **Testing**, Google issues refresh tokens that expire after 7 days for scopes beyond basic identity. Do not leave the production automation in Testing. After the one-account flow is verified, move the app to **In production**. For a personal/limited-audience app, Google may allow continued use without full verification (with an unverified-app warning and a limit on new users); if the Cloud Console explicitly requires scope verification for the scopes it classifies as sensitive/restricted, follow that screen's instructions. Google also offers a one-user **Personal mode**, which avoids verification and 7-day test-token expiration, but it only works when the project creator is also the YouTube authorizing account, so it does not fit the split-account setup.

No Google Cloud VM, storage bucket, Cloud Run service, free trial, or paid billing product is required by this worker. The YouTube Data API uses daily quotas; check the project's Quotas page. At 2–3 uploads per day, the default 100 `videos.insert` calls/day bucket is ample. Do not enable billing or add a payment method just for YouTube uploads. If Google Cloud blocks project creation or the channel account is blocked by an administrator/security policy, resolve that restriction through Google or the administrator; do not try to bypass an account suspension.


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
