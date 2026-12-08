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

### 2. Free YouTube publishing through your own Google Apps Script (no custom domain or OAuth client)

**Important:** This repository's current publisher uses the Apps Script webhook described below. The Desktop OAuth helper scripts `scripts/get_youtube_refresh_token.py` and `scripts/get_youtube_refresh_token.ps1` are legacy and are not used by the worker. You do not need the Google Cloud OAuth client you created earlier for this pipeline; do not add its Client ID/Secret/refresh token to GitHub for this route.

The production OAuth app/domain requirement can be avoided for this one-owner automation by using Apps Script's built-in authorization. Create the Apps Script project while signed in as the **Google account that owns the LosChaos YouTube channel**. Do not create a separate OAuth client, do not fill in a custom homepage/privacy URL, and do not link this script to the alternate Google Cloud project.

1. Open [script.google.com](https://script.google.com/) while signed in as the LosChaos channel owner and create a **New project** named `LosChaos YouTube Publisher`.
2. In **Services** (left side of editor), click **+ Add a service**, select **YouTube Data API v3**, and click **Add**.
3. In the repository, open `apps-script/Code.gs`. Copy the entire file into the Apps Script editor's `Code.gs`, replacing its starter code.
4. In Apps Script **Project Settings**, enable **Show "appsscript.json" manifest file in editor**. Open `appsscript.json` and replace it with the repository's `apps-script/appsscript.json`. Save the project.
5. From the function selector, run `testLosChaosChannel`. Approve Google's permission prompt using the channel-owner account. The execution log must show channel ID `UCTxrP7_dq1Rcx26SuGCgElA`. If it shows a different ID, stop; do not deploy.
6. Select and run `createWebhookSecret`. Open **Execution log**, copy the generated secret and keep it private.
7. Click **Deploy → New deployment → Select type → Web app**. Set **Execute as: Me** and **Who has access: Anyone**. Deploy and authorize if asked. Copy the Web app URL; it must end in `/exec`. The endpoint is protected by the long webhook secret, so never publish that secret or URL.
8. In GitHub → **Settings → Secrets and variables → Actions**, add:
   - `APPS_SCRIPT_WEBHOOK_URL` = deployed Web app URL ending in `/exec`
   - `APPS_SCRIPT_WEBHOOK_SECRET` = secret from `createWebhookSecret`
9. Keep the three Dropbox secrets. You no longer need `YOUTUBE_CLIENT_ID`, `YOUTUBE_CLIENT_SECRET`, or `YOUTUBE_REFRESH_TOKEN` for this publishing route.
10. In GitHub → **Settings → Secrets and variables → Actions → Variables**, set `AUTO_PUBLISH=true` only after the Apps Script test and deployment are complete.

Apps Script's official YouTube advanced service uses the YouTube Data API and prompts the script owner for authorization. It does not require you to build a separate OAuth consent screen/client. If Google displays an unverified-app warning, this is a personal-use script; review the requested scopes and proceed only if the script is the one you created and the channel ID test succeeds.

**Free-tier constraints:** Apps Script executions have a 6-minute maximum and `UrlFetchApp` responses are limited to 50 MB on consumer accounts. This worker therefore limits the processed MP4 to 45 MB. Large or slow uploads can still time out; those will remain in Dropbox and be reported as publish failures. The video upload itself still uses YouTube Data API quota.


### 3. Add GitHub Actions secrets

Open this private repository → **Settings → Secrets and variables → Actions** → **New repository secret**. Add:

| Secret | Value |
|---|---|
| `DROPBOX_APP_KEY` | Dropbox app key |
| `DROPBOX_APP_SECRET` | Dropbox app secret |
| `DROPBOX_REFRESH_TOKEN` | Dropbox OAuth refresh token |
| `APPS_SCRIPT_WEBHOOK_URL` | Deployed Google Apps Script Web app URL ending in `/exec` |
| `APPS_SCRIPT_WEBHOOK_SECRET` | Secret generated inside the Apps Script project |

For the first test, add only the three Dropbox secrets. Leave `AUTO_PUBLISH` unset or `false`; the worker will process and save the MP4 to Dropbox `/Processed` without publishing.

After checking the first processed file, deploy the Apps Script publisher as described above, verify `testLosChaosChannel` reports the exact LosChaos channel ID, add the two Apps Script secrets and only then set repository variable `AUTO_PUBLISH=true` to enable automatic scheduling. The current workflow logs show `AUTO_PUBLISH=false`, so GitHub is presently processing clips only and is not scheduling YouTube uploads. This is the publishing switch.

### 4. Run a test

Until Dropbox credentials are configured, this workflow is manual-only so it does not burn runner minutes on repeated authentication failures. Once the secrets are added and the first manual test succeeds, the hourly `schedule` trigger is enabled in `.github/workflows/dropbox-clip-pipeline.yml` (cron `53 * * * *` UTC, approximately minute 23 each hour in India).

Open **Actions → LosChaos Dropbox Clip Pipeline → Run workflow**. The first run creates `/Processed`, `/Failed`, and `/AutomationState` in Dropbox as needed.

After the hourly `schedule` trigger is enabled, GitHub scheduled jobs may start late during busy periods; hourly means periodic polling, not instant event delivery.

## Publishing behavior

- YouTube title uses descriptive words from the source filename when present; opaque filenames receive a generic GTA V title. Description and tags are conservative defaults. The free FFmpeg worker does not visually understand the gameplay scene, create scene-specific hooks, or generate speech captions.
- Before any upload, the Apps Script publisher runs `testLosChaosChannel()` and verifies that the executing Google account controls LosChaos channel ID `UCTxrP7_dq1Rcx26SuGCgElA`. A different channel stops the upload.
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
