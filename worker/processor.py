#!/usr/bin/env python3
"""Dropbox -> FFmpeg -> Dropbox -> optional YouTube scheduler for LosChaos."""

from __future__ import annotations

import json
import logging
import os
import re
import subprocess
import tempfile
from datetime import datetime, timedelta, time, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

import requests

LOG = logging.getLogger("loschaos-worker")
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")

DROPBOX_API = "https://api.dropboxapi.com/2"
DROPBOX_CONTENT = "https://content.dropboxapi.com/2"
DROPBOX_ROOT = "/Readyto Publish"
PROCESSED_ROOT = "/Processed"
FAILED_ROOT = "/Failed"
STATE_ROOT = "/AutomationState"
STATE_PATH = STATE_ROOT + "/processed.json"
SUPPORTED = {".mp4", ".mov", ".mkv", ".webm"}
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
IST = ZoneInfo("Asia/Kolkata")
MAX_SECONDS = int(os.getenv("MAX_SHORT_SECONDS", "180"))
MAX_UPLOAD_BYTES = int(os.getenv("MAX_UPLOAD_MB", "100")) * 1024 * 1024
AUTO_PUBLISH = os.getenv("AUTO_PUBLISH", "false").strip().lower() == "true"


class WorkerError(RuntimeError):
    pass


class Dropbox:
    def __init__(self):
        self.app_key = os.environ["DROPBOX_APP_KEY"]
        self.app_secret = os.environ["DROPBOX_APP_SECRET"]
        self.refresh_token = os.environ["DROPBOX_REFRESH_TOKEN"]
        self.token = None
        self.refresh()

    def refresh(self):
        response = requests.post(
            "https://api.dropboxapi.com/oauth2/token",
            data={"grant_type": "refresh_token", "refresh_token": self.refresh_token},
            auth=(self.app_key, self.app_secret),
            timeout=30,
        )
        response.raise_for_status()
        self.token = response.json()["access_token"]

    def headers(self):
        return {"Authorization": "Bearer " + self.token}

    def api(self, endpoint, payload):
        response = requests.post(
            f"{DROPBOX_API}/{endpoint}",
            headers={**self.headers(), "Content-Type": "application/json"},
            json=payload,
            timeout=60,
        )
        if response.status_code >= 400:
            raise WorkerError(f"Dropbox {endpoint} failed ({response.status_code}): {response.text[:500]}")
        return response.json() if response.content else {}

    def ensure_folder(self, path):
        response = requests.post(
            f"{DROPBOX_API}/files/create_folder_v2",
            headers={**self.headers(), "Content-Type": "application/json"},
            json={"path": path, "autorename": False},
            timeout=30,
        )
        if response.status_code == 409 and "conflict" in response.text.lower():
            return
        if response.status_code >= 400:
            raise WorkerError(f"Could not create Dropbox folder {path}: {response.text[:400]}")

    def list_raw_files(self):
        result = self.api("files/list_folder", {"path": DROPBOX_ROOT, "recursive": False})
        entries = list(result.get("entries", []))
        while result.get("has_more"):
            result = self.api("files/list_folder/continue", {"cursor": result["cursor"]})
            entries.extend(result.get("entries", []))
        return [
            item for item in entries
            if item.get(".tag") == "file"
            and Path(item.get("name", "")).suffix.lower() in SUPPORTED
        ]

    def download(self, path, destination):
        response = requests.post(
            f"{DROPBOX_CONTENT}/files/download",
            headers={
                **self.headers(),
                "Dropbox-API-Arg": json.dumps({"path": path}),
            },
            timeout=(30, 300),
        )
        if response.status_code >= 400:
            raise WorkerError(f"Dropbox download failed ({response.status_code}): {response.text[:400]}")
        destination.write_bytes(response.content)

    def upload(self, path, source, overwrite=False):
        mode = {" .tag": "overwrite"} if overwrite else {" .tag": "add"}
        # Dropbox API uses a tagged union represented as a string for mode.
        args = {
            "path": path,
            "mode": "overwrite" if overwrite else "add",
            "autorename": False,
            "mute": True,
            "strict_conflict": True,
        }
        with source.open("rb") as handle:
            response = requests.post(
                f"{DROPBOX_CONTENT}/files/upload",
                headers={
                    **self.headers(),
                    "Content-Type": "application/octet-stream",
                    "Dropbox-API-Arg": json.dumps(args),
                },
                data=handle,
                timeout=(30, 600),
            )
        if response.status_code >= 400:
            raise WorkerError(f"Dropbox upload failed ({response.status_code}): {response.text[:500]}")
        return response.json()

    def read_state(self):
        response = requests.post(
            f"{DROPBOX_CONTENT}/files/download",
            headers={**self.headers(), "Dropbox-API-Arg": json.dumps({"path": STATE_PATH})},
            timeout=(30, 60),
        )
        if response.status_code == 409 and "not_found" in response.text.lower():
            return {"version": 1, "files": {}}
        if response.status_code >= 400:
            raise WorkerError(f"Could not read Dropbox state file: {response.text[:400]}")
        try:
            return json.loads(response.content.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise WorkerError(f"Dropbox state file is invalid JSON: {exc}") from exc

    def write_state(self, state, local_path):
        local_path.write_text(json.dumps(state, indent=2, sort_keys=True), encoding="utf-8")
        self.upload(STATE_PATH, local_path, overwrite=True)


def probe(path: Path):
    completed = subprocess.run(
        [
            "ffprobe", "-v", "error", "-show_entries",
            "format=duration:stream=codec_type,width,height,avg_frame_rate",
            "-of", "json", str(path),
        ],
        capture_output=True, text=True, check=True, timeout=60,
    )
    data = json.loads(completed.stdout)
    video = next((s for s in data.get("streams", []) if s.get("codec_type") == "video"), None)
    if not video:
        raise WorkerError("Input has no video stream.")
    duration = float(data.get("format", {}).get("duration", 0))
    if duration <= 0:
        raise WorkerError("Could not determine a valid video duration.")
    return {
        "duration": duration,
        "width": int(video.get("width", 0)),
        "height": int(video.get("height", 0)),
        "fps": video.get("avg_frame_rate", "unknown"),
        "has_audio": any(s.get("codec_type") == "audio" for s in data.get("streams", [])),
    }


def process_video(source: Path, output: Path):
    source_info = probe(source)
    if source_info["duration"] > MAX_SECONDS:
        raise WorkerError(
            f"Clip is {source_info['duration']:.1f}s; configured limit is {MAX_SECONDS}s. "
            "It was not arbitrarily cut. Shorten it or change MAX_SHORT_SECONDS."
        )
    if not Path(FONT).exists():
        raise WorkerError(f"Watermark font is missing: {FONT}")

    filters = (
        "[0:v]split=2[bg][fg];"
        "[bg]scale=1080:1920:force_original_aspect_ratio=increase,"
        "crop=1080:1920,boxblur=18:1[bg2];"
        "[fg]scale=1080:1920:force_original_aspect_ratio=decrease[fg2];"
        "[bg2][fg2]overlay=(W-w)/2:(H-h)/2,"
        f"drawtext=fontfile={FONT}:text='LOSCHAOS':fontcolor=white@0.88:"
        "fontsize=42:borderw=3:bordercolor=black@0.75:"
        "x=w-tw-58:y=h-th-72,"
        "fps=30,format=yuv420p[v]"
    )
    command = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-i", str(source),
        "-filter_complex", filters,
        "-map", "[v]", "-map", "0:a?",
        "-c:v", "libx264", "-preset", "veryfast", "-crf", "22",
        "-maxrate", "5M", "-bufsize", "10M",
        "-c:a", "aac", "-b:a", "160k",
        "-map_metadata", "-1", "-map_chapters", "-1",
        "-movflags", "+faststart", "-metadata", "comment=",
        str(output),
    ]
    completed = subprocess.run(command, capture_output=True, text=True, timeout=900)
    if completed.returncode != 0:
        raise WorkerError("FFmpeg export failed: " + (completed.stderr[-1500:] or "unknown FFmpeg error"))

    result = probe(output)
    size = output.stat().st_size
    if result["width"] != 1080 or result["height"] != 1920:
        raise WorkerError(f"Export dimensions are {result['width']}x{result['height']}, expected 1080x1920.")
    if abs(result["duration"] - source_info["duration"]) > max(1.0, source_info["duration"] * 0.02):
        raise WorkerError("Export duration differs unexpectedly from the source.")
    if size <= 0 or size > MAX_UPLOAD_BYTES:
        raise WorkerError(f"Export size {size / 1024 / 1024:.1f} MB exceeds the {MAX_UPLOAD_BYTES / 1024 / 1024:.0f} MB limit.")
    return {"source": source_info, "output": result, "size": size}


def next_publish_slot(state):
    now = datetime.now(IST)
    reserved = {
        item.get("youtube_publish_at")
        for item in state.get("files", {}).values()
        if item.get("youtube_publish_at") and item.get("status") == "scheduled"
    }
    candidates = []
    for offset in range(0, 22):
        day = (now + timedelta(days=offset)).date()
        if day.weekday() not in (2, 4, 6):  # Wednesday, Friday, Sunday
            continue
        candidate = datetime.combine(day, time(16, 0), tzinfo=IST)
        if candidate <= now:
            continue
        iso = candidate.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
        if iso in reserved:
            continue
        iso_year, iso_week, _ = candidate.isocalendar()
        week_count = 0
        for item in state.get("files", {}).values():
            value = item.get("youtube_publish_at")
            if not value or item.get("status") != "scheduled":
                continue
            try:
                existing = datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(IST)
            except ValueError:
                continue
            if existing.isocalendar()[:2] == (iso_year, iso_week):
                week_count += 1
        if week_count < 3:
            candidates.append((candidate, iso))
    if not candidates:
        raise WorkerError("No publishing slot available in the next 3 weeks.")
    return candidates[0][1]


def youtube_configured():
    required = ("YOUTUBE_CLIENT_ID", "YOUTUBE_CLIENT_SECRET", "YOUTUBE_REFRESH_TOKEN")
    return all(os.getenv(key) for key in required)


def youtube_schedule(file_path: Path, state_entry: dict, state: dict):
    from google.oauth2.credentials import Credentials
    from google.auth.transport.requests import Request
    from googleapiclient.discovery import build
    from googleapiclient.http import MediaFileUpload

    credentials = Credentials(
        token=None,
        refresh_token=os.environ["YOUTUBE_REFRESH_TOKEN"],
        token_uri="https://oauth2.googleapis.com/token",
        client_id=os.environ["YOUTUBE_CLIENT_ID"],
        client_secret=os.environ["YOUTUBE_CLIENT_SECRET"],
        scopes=["https://www.googleapis.com/auth/youtube.upload"],
    )
    credentials.refresh(Request())
    service = build("youtube", "v3", credentials=credentials, cache_discovery=False)

    publish_at = next_publish_slot(state)
    body = {
        "snippet": {
            "title": "GTA V Gameplay Moment 🎮 #Shorts",
            "description": "GTA V gameplay edited by LosChaos.\\n#GTA5 #GTAV #GamingShorts #Shorts",
            "tags": ["GTA 5", "GTA V", "GTA gameplay", "Gaming Shorts", "LosChaos"],
            "categoryId": "20",
        },
        "status": {
            "privacyStatus": "private",
            "publishAt": publish_at,
            "selfDeclaredMadeForKids": False,
        },
    }
    media = MediaFileUpload(str(file_path), mimetype="video/mp4", chunksize=8 * 1024 * 1024, resumable=True)
    request = service.videos().insert(part="snippet,status", body=body, media_body=media)
    response = None
    while response is None:
        _, response = request.next_chunk()
    return {"video_id": response["id"], "publish_at": publish_at}


def slugify(name):
    value = Path(name).stem.lower()
    value = re.sub(r"[^a-z0-9]+", "_", value).strip("_")
    return (value[:60] or "gameplay_clip")


def main():
    dbx = Dropbox()
    for folder in (PROCESSED_ROOT, FAILED_ROOT, STATE_ROOT):
        dbx.ensure_folder(folder)

    state = dbx.read_state()
    state.setdefault("version", 1)
    state.setdefault("files", {})

    # Process only new file revisions; one clip per run to control free Actions minutes.
    raw_files = sorted(dbx.list_raw_files(), key=lambda item: item.get("server_modified", ""))
    for item in raw_files:
        path = item.get("path_display") or item.get("path_lower")
        if not path:
            continue
        rev = item.get("rev", "")
        previous = state["files"].get(path, {})
        if previous.get("source_rev") == rev and previous.get("status") in {
            "ready_for_publish", "scheduled", "failed"
        }:
            continue

        name = item["name"]
        output_name = f"LosChaos_Processed_{slugify(name)}_{datetime.now(IST):%Y%m%d}.mp4"
        output_path = PROCESSED_ROOT + "/" + output_name
        LOG.info("Processing new Dropbox clip: %s", path)

        with tempfile.TemporaryDirectory(prefix="loschaos-") as temp:
            work = Path(temp)
            input_path = work / name
            output_file = work / output_name
            try:
                dbx.download(path, input_path)
                qa = process_video(input_path, output_file)
                dbx.upload(output_path, output_file, overwrite=False)
                state["files"][path] = {
                    "source_rev": rev,
                    "status": "ready_for_publish",
                    "processed_path": output_path,
                    "output_name": output_name,
                    "duration_seconds": round(qa["output"]["duration"], 2),
                    "size_bytes": qa["size"],
                    "processed_at": datetime.now(timezone.utc).isoformat(),
                }
                dbx.write_state(state, work / "state.json")
                LOG.info("Processed and QA-passed: %s (%s bytes)", output_path, qa["size"])
            except Exception as exc:
                LOG.exception("Clip processing failed: %s", name)
                message = f"File: {name}\\nSource: {path}\\nFailure: {exc}\\n"
                failure_path = FAILED_ROOT + "/" + output_name.replace(".mp4", ".txt")
                diagnostic = work / "failure.txt"
                diagnostic.write_text(message, encoding="utf-8")
                try:
                    dbx.upload(failure_path, diagnostic, overwrite=True)
                except Exception:
                    LOG.exception("Could not write failure diagnostic to Dropbox.")
                state["files"][path] = {
                    "source_rev": rev,
                    "status": "failed",
                    "error": str(exc)[:1000],
                    "failed_at": datetime.now(timezone.utc).isoformat(),
                }
                dbx.write_state(state, work / "state.json")
                continue

        # One processed clip per invocation; remaining files wait for the next hourly run.
        break

    # Retry publishing of prior processed outputs when credentials and switch are present.
    if AUTO_PUBLISH and youtube_configured():
        pending = [
            (source_path, entry)
            for source_path, entry in state["files"].items()
            if entry.get("status") == "ready_for_publish" and entry.get("processed_path")
        ]
        if pending:
            source_path, entry = sorted(pending, key=lambda pair: pair[1].get("processed_at", ""))[0]
            with tempfile.TemporaryDirectory(prefix="loschaos-youtube-") as temp:
                local = Path(temp) / entry["output_name"]
                try:
                    dbx.download(entry["processed_path"], local)
                    result = youtube_schedule(local, entry, state)
                    entry["status"] = "scheduled"
                    entry["youtube_video_id"] = result["video_id"]
                    entry["youtube_publish_at"] = result["publish_at"]
                    entry["youtube_url"] = "https://youtube.com/shorts/" + result["video_id"]
                    entry["scheduled_at"] = datetime.now(timezone.utc).isoformat()
                    LOG.info("YouTube video scheduled: %s at %s", entry["youtube_url"], result["publish_at"])
                except Exception as exc:
                    entry["publish_error"] = str(exc)[:1000]
                    entry["publish_error_at"] = datetime.now(timezone.utc).isoformat()
                    LOG.exception("YouTube scheduling failed. Processed file remains in Dropbox.")
                dbx.write_state(state, Path(temp) / "state.json")
    elif not AUTO_PUBLISH:
        LOG.info("AUTO_PUBLISH is false. Processed files remain in Dropbox /Processed for review.")
    elif not youtube_configured():
        LOG.info("YouTube secrets are not configured. Processed files remain in Dropbox /Processed.")

    LOG.info("Worker run completed.")


if __name__ == "__main__":
    main()
