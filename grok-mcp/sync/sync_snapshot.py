#!/usr/bin/env python3
"""Build a sanitized metadata snapshot from goodvibrations HQ local stores
and optionally push it to the Cloudflare Worker MCP server.
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

APPLE_EPOCH_OFFSET = 978307200  # Seconds between 1970-01-01 and 2001-01-01

DEFAULT_DATA_DIR = (
    Path.home() / "Library" / "Application Support" / "Backstage"
)
DEFAULT_CONFIG_PATH = (
    Path.home() / ".config" / "goodvibrations-grok-sync" / "config.json"
)

DEFAULT_ABLETON_PREFS_DIR = (
    Path.home() / "Library" / "Preferences" / "Ableton"
)

ABLETON_LOG_MARKERS = (
    ': info: Loading document "',
    ': info: Saving document "',
    ': info: Document "',
    'Loading document "',
    'Saving document "',
    'Loaded document: "',
    'LoadDocument: "',
    'Document: "',
)

STAGE_TITLES = {
    1: "Idea / Loop",
    2: "Structure",
    3: "Full Track",
    4: "Mix",
    5: "Done",
    6: "Master",
}


def parse_ableton_log_timestamp(raw: str) -> dt.datetime | None:
    text = raw.strip()
    if not text:
        return None
    for fmt in ("%Y-%m-%dT%H:%M:%S.%f", "%Y-%m-%dT%H:%M:%S"):
        try:
            # Ableton Log.txt timestamps without zone are local time.
            local_tz = dt.datetime.now().astimezone().tzinfo
            return dt.datetime.strptime(text, fmt).replace(tzinfo=local_tz).astimezone(dt.timezone.utc)
        except ValueError:
            continue
    try:
        iso = text[:-1] + "+00:00" if text.endswith("Z") else text
        parsed = dt.datetime.fromisoformat(iso)
        if parsed.tzinfo is None:
            local_tz = dt.datetime.now().astimezone().tzinfo
            parsed = parsed.replace(tzinfo=local_tz)
        return parsed.astimezone(dt.timezone.utc)
    except ValueError:
        return None


def extract_loaded_als_paths(log_text: str, since_utc: dt.datetime | None = None) -> list[str]:
    docs: list[str] = []
    for raw_line in reversed(log_text.splitlines()):
        if '.als"' not in raw_line and '.ALS"' not in raw_line:
            continue
        matched_idx = -1
        matched_marker = ""
        for marker in ABLETON_LOG_MARKERS:
            idx = raw_line.find(marker)
            if idx != -1:
                matched_idx = idx
                matched_marker = marker
                break
        if matched_idx == -1:
            continue

        if since_utc is not None:
            prefix = raw_line[:matched_idx].strip()
            date_part = prefix.split(": ", 1)[0].strip()
            ts = parse_ableton_log_timestamp(date_part) or parse_ableton_log_timestamp(prefix)
            if ts is not None and ts < since_utc:
                continue

        path_start = matched_idx + len(matched_marker)
        closing_quote = raw_line.find('"', path_start)
        if closing_quote == -1:
            continue
        doc_path = raw_line[path_start:closing_quote]
        lowered = doc_path.lower()
        if not lowered.endswith(".als"):
            continue
        if "/user library/defaults/creating tracks/" in lowered:
            continue
        docs.append(doc_path)
    return docs


def detect_running_ableton() -> tuple[str | None, dt.datetime | None]:
    """Return (ableton_app_name, launch_time_utc) if any Ableton Live version is running."""
    try:
        proc = subprocess.run(
            ["ps", "-axo", "lstart=,command="],
            capture_output=True,
            text=True,
            timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return None, None

    if proc.returncode != 0:
        return None, None

    app_pattern = re.compile(r"(/[^/\n]*Ableton[^/\n]*\.app)/Contents/MacOS/Live\b", re.IGNORECASE)
    local_tz = dt.datetime.now().astimezone().tzinfo

    best_app: str | None = None
    best_launch: dt.datetime | None = None
    for line in proc.stdout.splitlines():
        match = app_pattern.search(line)
        if not match:
            continue
        app_path = match.group(1)
        app_name = Path(app_path).stem
        lstart_str = " ".join(line[:match.start()].strip().split()[:5])
        launch_dt: dt.datetime | None = None
        if lstart_str:
            try:
                launch_dt = (
                    dt.datetime.strptime(lstart_str, "%a %b %d %H:%M:%S %Y")
                    .replace(tzinfo=local_tz)
                    .astimezone(dt.timezone.utc)
                )
            except ValueError:
                launch_dt = None
        if best_app is None or (launch_dt and (best_launch is None or launch_dt > best_launch)):
            best_app = app_name
            best_launch = launch_dt

    return best_app, best_launch


def find_ableton_log_documents(
    prefs_dir: Path,
    ableton_app_name: str | None,
    launch_dt: dt.datetime | None,
) -> list[str]:
    if not prefs_dir.is_dir():
        return []

    log_files: list[Path] = []
    for child in prefs_dir.iterdir():
        if child.is_dir() and child.name.startswith("Live "):
            log_file = child / "Log.txt"
            if log_file.is_file():
                log_files.append(log_file)
    if not log_files:
        return []

    if ableton_app_name:
        ver_match = re.search(r"Live\s+(\d+)", ableton_app_name, re.IGNORECASE)
        if ver_match:
            prefix = f"Live {ver_match.group(1)}"
            matching = [lf for lf in log_files if lf.parent.name.startswith(prefix)]
            if matching:
                log_files = matching

    newest_log = max(log_files, key=lambda p: p.stat().st_mtime)
    since_utc = (launch_dt - dt.timedelta(seconds=60)) if launch_dt else None

    try:
        size = newest_log.stat().st_size
        # Read tail up to 4 MB first for speed.
        read_bytes = min(size, 4_194_304)
        with newest_log.open("rb") as fh:
            if size > read_bytes:
                fh.seek(size - read_bytes)
            text = fh.read().decode("utf-8", errors="replace")
        return extract_loaded_als_paths(text, since_utc=since_utc)
    except OSError:
        return []


def match_project_for_document(
    doc_path: str,
    raw_projects: list[dict[str, Any]],
    root_path: str | None,
) -> tuple[str | None, str | None]:
    norm_doc = doc_path.rstrip("/")
    doc_lower = norm_doc.lower()
    doc_filename = Path(norm_doc).name
    doc_stem = Path(norm_doc).stem.lower()
    doc_parent = Path(norm_doc).parent.name.lower()

    # 1. Exact .als version URL match
    for proj in raw_projects:
        for ver in proj.get("versions") or []:
            v_path = extract_path(ver.get("url"))
            if v_path and v_path.rstrip("/") == norm_doc:
                name = str(proj.get("name") or "Untitled").strip()
                rel = make_relative_path(extract_path(proj.get("folderURL")), root_path, name)
                return name, rel

    # 2. Longest containing project folder path
    containing: tuple[int, dict[str, Any]] | None = None
    for proj in raw_projects:
        folder = extract_path(proj.get("folderURL"))
        if folder and doc_path.startswith(folder.rstrip("/") + "/"):
            if containing is None or len(folder) > containing[0]:
                containing = (len(folder), proj)
    if containing is not None:
        proj = containing[1]
        name = str(proj.get("name") or "Untitled").strip()
        rel = make_relative_path(extract_path(proj.get("folderURL")), root_path, name)
        return name, rel

    # 3. Parent folder name or exact .als filename match
    for proj in raw_projects:
        folder = extract_path(proj.get("folderURL"))
        if folder and Path(folder).name.lower() == doc_parent:
            name = str(proj.get("name") or "Untitled").strip()
            return name, make_relative_path(folder, root_path, name)
        for ver in proj.get("versions") or []:
            v_path = extract_path(ver.get("url"))
            if v_path and Path(v_path).name.lower() == doc_filename.lower():
                name = str(proj.get("name") or "Untitled").strip()
                return name, make_relative_path(folder, root_path, name)

    # 4. BaseFiles / recovery filename match against project name
    if doc_stem:
        for proj in raw_projects:
            name = str(proj.get("name") or "").strip()
            if len(name) >= 4 and name.lower() in doc_stem:
                folder = extract_path(proj.get("folderURL"))
                return name, make_relative_path(folder, root_path, name)

    return None, None


def detect_currently_working_on(
    raw_projects: list[dict[str, Any]],
    root_path: str | None,
    synced_at: str,
    prefs_dir: Path = DEFAULT_ABLETON_PREFS_DIR,
    running_override: tuple[str | None, dt.datetime | None] | None = None,
) -> dict[str, Any]:
    if running_override is not None:
        app_name, launch_dt = running_override
    else:
        app_name, launch_dt = detect_running_ableton()

    if not app_name:
        return {
            "abletonRunning": False,
            "abletonApp": None,
            "projectName": None,
            "relativePath": None,
            "activeDocument": None,
            "detectedAt": synced_at,
        }

    docs = find_ableton_log_documents(prefs_dir, app_name, launch_dt)
    active_doc_name = Path(docs[0]).name if docs else None
    proj_name = None
    rel_path = None
    for doc_path in docs:
        proj_name, rel_path = match_project_for_document(doc_path, raw_projects, root_path)
        if proj_name:
            active_doc_name = Path(doc_path).name
            break

    return {
        "abletonRunning": True,
        "abletonApp": app_name,
        "projectName": proj_name,
        "relativePath": rel_path,
        "activeDocument": active_doc_name,
        "detectedAt": synced_at,
    }


def parse_swift_date(value: Any) -> str | None:
    if value is None:
        return None
    if isinstance(value, (int, float)):
        # Swift JSONEncoder defaults to seconds since 2001-01-01.
        unix_ts = float(value) + APPLE_EPOCH_OFFSET
        if unix_ts <= 0:
            return None
        return (
            dt.datetime.fromtimestamp(unix_ts, tz=dt.timezone.utc)
            .replace(microsecond=0)
            .isoformat()
            .replace("+00:00", "Z")
        )
    if isinstance(value, str) and value.strip():
        return value.strip()
    return None


def extract_path(url_value: Any) -> str | None:
    if isinstance(url_value, str):
        raw = url_value.strip()
    elif isinstance(url_value, dict):
        raw = str(url_value.get("relative") or "").strip()
    else:
        return None

    if not raw:
        return None
    if raw.startswith("file://"):
        parsed = urllib.parse.urlparse(raw)
        path = urllib.parse.unquote(parsed.path)
        return path.rstrip("/") or "/"
    return raw.rstrip("/") or "/"


def load_json(path: Path, default: Any) -> Any:
    if not path.exists():
        return default
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return default


def flatten_projects(folder_tree: list[dict[str, Any]]) -> list[dict[str, Any]]:
    projects: list[dict[str, Any]] = []
    stack = list(folder_tree)
    while stack:
        node = stack.pop(0)
        if isinstance(node, dict):
            project = node.get("project")
            if isinstance(project, dict):
                projects.append(project)
            children = node.get("children")
            if isinstance(children, list):
                stack[0:0] = children
    return projects


def make_relative_path(folder_path: str | None, root_path: str | None, fallback_name: str) -> str:
    if not folder_path:
        return fallback_name
    if root_path:
        norm_root = root_path.rstrip("/")
        if folder_path == norm_root:
            return fallback_name
        prefix = norm_root + "/"
        if folder_path.startswith(prefix):
            return folder_path[len(prefix):]
    return Path(folder_path).name or fallback_name


def build_snapshot(
    data_dir: Path = DEFAULT_DATA_DIR,
    now: dt.datetime | None = None,
    detect_session: bool = True,
    ableton_prefs_dir: Path = DEFAULT_ABLETON_PREFS_DIR,
    running_ableton_override: tuple[str | None, dt.datetime | None] | None = None,
) -> dict[str, Any]:
    now_dt = now or dt.datetime.now(tz=dt.timezone.utc)
    synced_at = now_dt.replace(microsecond=0).isoformat().replace("+00:00", "Z")

    library = load_json(data_dir / "library-snapshot.json", {})
    metadata_map = load_json(data_dir / "project-metadata.json", {})
    notes_map = load_json(data_dir / "project-notes.json", {})
    todos_map = load_json(data_dir / "project-todos.json", {})
    progress_map = load_json(data_dir / "project-progress.json", {})
    daily_focus_raw = load_json(data_dir / "daily-focus.json", [])
    favorites_raw = load_json(data_dir / "favorites.json", [])

    root_path = extract_path(library.get("rootPath")) if isinstance(library, dict) else None
    library_updated_at = (
        parse_swift_date(library.get("updatedAt")) if isinstance(library, dict) else None
    )
    raw_projects = (
        flatten_projects(library.get("folderTree", []))
        if isinstance(library, dict) and isinstance(library.get("folderTree"), list)
        else []
    )

    favorites_set = {
        p.rstrip("/") for p in favorites_raw if isinstance(p, str) and p.strip()
    }

    project_name_by_path: dict[str, str] = {}
    sanitized_projects: list[dict[str, Any]] = []

    for proj in raw_projects:
        name = str(proj.get("name") or "Untitled").strip()
        folder_path = extract_path(proj.get("folderURL"))
        if folder_path:
            project_name_by_path[folder_path] = name

        rel_path = make_relative_path(folder_path, root_path, name)
        meta = metadata_map.get(folder_path, {}) if folder_path else {}
        progress = progress_map.get(folder_path, {}) if folder_path else {}
        notes = notes_map.get(folder_path, "") if folder_path else ""
        raw_todos = todos_map.get(folder_path, []) if folder_path else []

        stage_raw = progress.get("stage", 1) if isinstance(progress, dict) else 1
        stage_title = STAGE_TITLES.get(stage_raw, "Idea / Loop")

        exports = []
        for track in proj.get("tracks") or []:
            t_path = extract_path(track.get("url"))
            if not t_path:
                continue
            exports.append(
                {
                    "name": Path(t_path).name,
                    "folder": track.get("relativeFolder") or "",
                    "modifiedAt": parse_swift_date(track.get("modificationDate")),
                }
            )
        exports.sort(key=lambda item: item.get("modifiedAt") or "", reverse=True)

        versions = []
        for ver in proj.get("versions") or []:
            v_path = extract_path(ver.get("url"))
            if not v_path:
                continue
            versions.append(
                {
                    "name": Path(v_path).name,
                    "modifiedAt": parse_swift_date(ver.get("modificationDate")),
                }
            )
        versions.sort(key=lambda item: item.get("modifiedAt") or "", reverse=True)

        todos = []
        for todo in raw_todos if isinstance(raw_todos, list) else []:
            title = str(todo.get("title") or "").strip()
            if not title:
                continue
            todos.append(
                {
                    "title": title,
                    "isCompleted": bool(todo.get("isCompleted", False)),
                    "createdAt": parse_swift_date(todo.get("createdAt")),
                }
            )

        priority_raw = meta.get("priority") if isinstance(meta, dict) else None
        priority_label = f"P{priority_raw}" if isinstance(priority_raw, int) else None
        raw_activity = proj.get("activity") if isinstance(proj.get("activity"), dict) else {}

        sanitized_projects.append(
            {
                "name": name,
                "relativePath": rel_path,
                "isFavourite": bool(folder_path and folder_path in favorites_set),
                "stage": stage_title,
                "stageChangedAt": parse_swift_date(progress.get("stageChangedAt")) if isinstance(progress, dict) else None,
                "sparkRating": progress.get("sparkRating", 0) if isinstance(progress, dict) else 0,
                "nextMove": (progress.get("nextMove") or "").strip() if isinstance(progress, dict) else "",
                "rating": meta.get("rating") if isinstance(meta, dict) else None,
                "priority": priority_label,
                "bpm": proj.get("bpm"),
                "key": proj.get("key"),
                "musicalKey": meta.get("musicalKey") if isinstance(meta, dict) else None,
                "timeSignature": proj.get("timeSignature"),
                "liveVersion": proj.get("liveVersion"),
                "tracksCount": proj.get("tracksCount"),
                "samplesCount": proj.get("samplesCount"),
                "tags": proj.get("tags") or [],
                "plugins": proj.get("plugins") or [],
                "projectKind": meta.get("projectKind") if isinstance(meta, dict) else None,
                "clientName": meta.get("clientName") if isinstance(meta, dict) else None,
                "productionPhase": meta.get("productionPhase") if isinstance(meta, dict) else None,
                "targetDeadline": parse_swift_date(meta.get("targetDeadline")) if isinstance(meta, dict) else None,
                "personalCategory": meta.get("personalCategory") if isinstance(meta, dict) else None,
                "isOffloaded": bool(proj.get("isOffloaded", False)),
                "notes": notes if isinstance(notes, str) else "",
                "todos": todos,
                "exports": exports[:25],
                "versions": versions[:25],
                "creationDate": parse_swift_date(proj.get("creationDate")),
                "latestModification": parse_swift_date(proj.get("latestModification")),
                "activity": {
                    "backupCount": raw_activity.get("backupCount", 0),
                    "sessionCount": raw_activity.get("sessionCount", 0),
                    "estimatedWorkTimeSeconds": raw_activity.get("estimatedWorkTime", 0),
                    "firstSave": parse_swift_date(raw_activity.get("firstSave")),
                    "latestSave": parse_swift_date(raw_activity.get("latestSave")),
                },
            }
        )

    daily_focus = []
    for item in daily_focus_raw if isinstance(daily_focus_raw, list) else []:
        title = str(item.get("title") or "").strip()
        if not title:
            continue
        p_path = extract_path(item.get("projectPath"))
        daily_focus.append(
            {
                "title": title,
                "projectName": project_name_by_path.get(p_path) if p_path else None,
                "relativePath": make_relative_path(p_path, root_path, "") if p_path else None,
                "isCompleted": item.get("completedAt") is not None,
                "createdAt": parse_swift_date(item.get("createdAt")),
                "completedAt": parse_swift_date(item.get("completedAt")),
            }
        )

    currently_working_on = (
        detect_currently_working_on(
            raw_projects,
            root_path,
            synced_at,
            prefs_dir=ableton_prefs_dir,
            running_override=running_ableton_override,
        )
        if detect_session
        else {
            "abletonRunning": False,
            "abletonApp": None,
            "projectName": None,
            "relativePath": None,
            "activeDocument": None,
            "detectedAt": synced_at,
        }
    )

    return {
        "version": 1,
        "syncedAt": synced_at,
        "libraryUpdatedAt": library_updated_at,
        "currentlyWorkingOn": currently_working_on,
        "projects": sanitized_projects,
        "dailyFocus": daily_focus,
    }


def snapshot_digest(snapshot: dict[str, Any]) -> str:
    # Exclude syncedAt and detectedAt so unchanged state doesn't trigger redundant uploads.
    cur = dict(snapshot.get("currentlyWorkingOn") or {})
    cur.pop("detectedAt", None)
    stable = {
        "version": snapshot.get("version"),
        "libraryUpdatedAt": snapshot.get("libraryUpdatedAt"),
        "currentlyWorkingOn": cur,
        "projects": snapshot.get("projects"),
        "dailyFocus": snapshot.get("dailyFocus"),
    }
    encoded = json.dumps(stable, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


def load_sync_config(config_path: Path) -> tuple[str, str]:
    env_url = os.environ.get("GROK_SYNC_URL", "").strip()
    env_token = os.environ.get("GROK_SYNC_TOKEN", "").strip()
    if env_url and env_token:
        return env_url, env_token

    cfg = load_json(config_path, {})
    url = env_url or str(cfg.get("syncUrl") or "").strip()
    token = env_token or str(cfg.get("syncToken") or "").strip()
    return url, token


def upload_snapshot(sync_url: str, sync_token: str, snapshot: dict[str, Any]) -> dict[str, Any]:
    endpoint = sync_url.rstrip("/")
    if not endpoint.endswith("/sync"):
        endpoint = f"{endpoint}/sync"

    body = json.dumps(snapshot, separators=(",", ":")).encode("utf-8")
    req = urllib.request.Request(
        endpoint,
        data=body,
        method="POST",
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {sync_token}",
            "User-Agent": "goodvibrations-grok-sync/1.0",
        },
    )
    with urllib.request.urlopen(req, timeout=20) as resp:
        return json.loads(resp.read().decode("utf-8"))


def init_config(config_path: Path, sync_url: str, sync_token: str) -> None:
    config_path.parent.mkdir(parents=True, exist_ok=True)
    payload = {"syncUrl": sync_url.strip(), "syncToken": sync_token.strip()}
    config_path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    os.chmod(config_path, 0o600)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Sync sanitized goodvibrations HQ metadata to Cloudflare Worker MCP."
    )
    parser.add_argument("--data-dir", type=Path, default=DEFAULT_DATA_DIR)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG_PATH)
    parser.add_argument("--dry-run", action="store_true", help="Build snapshot without uploading.")
    parser.add_argument("--out", type=Path, help="Optional file path to write the snapshot JSON.")
    parser.add_argument(
        "--watch",
        type=float,
        metavar="SECONDS",
        help="Poll every N seconds and upload whenever snapshot contents change.",
    )
    parser.add_argument("--init-config", nargs=2, metavar=("WORKER_URL", "SYNC_TOKEN"))
    args = parser.parse_args(argv)

    if args.init_config:
        init_config(args.config, args.init_config[0], args.init_config[1])
        print(f"Saved config to {args.config} (mode 0600)")
        return 0

    def run_once(last_digest: str | None = None) -> str | None:
        snapshot = build_snapshot(args.data_dir)
        digest = snapshot_digest(snapshot)

        if args.out:
            args.out.write_text(json.dumps(snapshot, indent=2) + "\n", encoding="utf-8")

        if args.dry_run:
            summary = {
                "projects": len(snapshot["projects"]),
                "dailyFocus": len(snapshot["dailyFocus"]),
                "digest": digest[:12],
                "sampleProject": snapshot["projects"][0]["name"] if snapshot["projects"] else None,
            }
            print(json.dumps(summary, indent=2))
            return digest

        if last_digest == digest:
            return digest

        sync_url, sync_token = load_sync_config(args.config)
        if not sync_url or not sync_token:
            print(
                f"Missing syncUrl/syncToken. Set GROK_SYNC_URL & GROK_SYNC_TOKEN or run --init-config (config: {args.config}).",
                file=sys.stderr,
            )
            raise SystemExit(2)

        try:
            res = upload_snapshot(sync_url, sync_token, snapshot)
            print(f"[{snapshot['syncedAt']}] Synced {res.get('projectCount')} projects")
            return digest
        except urllib.error.HTTPError as exc:
            err_body = exc.read().decode("utf-8", errors="replace")
            print(f"Upload failed (HTTP {exc.code}): {err_body}", file=sys.stderr)
            return last_digest
        except urllib.error.URLError as exc:
            print(f"Network error during upload: {exc.reason}", file=sys.stderr)
            return last_digest

    if args.watch:
        interval = max(5.0, float(args.watch))
        last_digest: str | None = None
        while True:
            last_digest = run_once(last_digest)
            time.sleep(interval)
    else:
        run_once()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
