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
import uuid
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

STAGE_BY_TITLE = {title: code for code, title in STAGE_TITLES.items()}


def normalize_completion_percent(value: Any) -> int | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if isinstance(value, float) and not value.is_integer():
        return None
    return max(0, min(100, int(value)))


def iso_to_swift_date(value: Any) -> float | None:
    if isinstance(value, (int, float)):
        return float(value)
    if not isinstance(value, str) or not value.strip():
        return None
    raw = value.strip()
    if raw.endswith("Z"):
        raw = raw[:-1] + "+00:00"
    try:
        parsed = dt.datetime.fromisoformat(raw)
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=dt.timezone.utc)
        return parsed.timestamp() - APPLE_EPOCH_OFFSET
    except ValueError:
        return None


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
                "completionPercent": normalize_completion_percent(progress.get("completionPercent")) if isinstance(progress, dict) else None,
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


def upload_snapshot(
    sync_url: str,
    sync_token: str,
    snapshot: dict[str, Any],
    ack_mutation_ids: list[str] | None = None,
) -> dict[str, Any]:
    endpoint = sync_url.rstrip("/")
    if not endpoint.endswith("/sync"):
        endpoint = f"{endpoint}/sync"

    payload = dict(snapshot)
    if ack_mutation_ids:
        payload["ackMutationIds"] = ack_mutation_ids

    body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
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


def fetch_pending_mutations(sync_url: str, sync_token: str) -> list[dict[str, Any]]:
    base = sync_url.rstrip("/")
    if base.endswith("/sync"):
        base = base[:-5]
    endpoint = f"{base}/pending"

    req = urllib.request.Request(
        endpoint,
        method="GET",
        headers={
            "Authorization": f"Bearer {sync_token}",
            "User-Agent": "goodvibrations-grok-sync/1.0",
        },
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        data = json.loads(resp.read().decode("utf-8"))
        pending = data.get("pending")
        return pending if isinstance(pending, list) else []


def is_app_running() -> bool:
    try:
        res = subprocess.run(["pgrep", "-x", "demos"], capture_output=True, timeout=3)
        return res.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = path.with_name(f".{path.name}.tmp.{os.getpid()}")
    tmp_path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp_path, path)


def resolve_disk_project_path(
    mutation: dict[str, Any],
    raw_projects: list[dict[str, Any]],
    root_path: str | None,
) -> str | None:
    rel = str(mutation.get("relativePath") or "").strip().strip("/")
    name = str(mutation.get("projectName") or "").strip()

    if rel and root_path:
        candidate = str((Path(root_path) / rel)).rstrip("/")
        for proj in raw_projects:
            folder = extract_path(proj.get("folderURL"))
            if folder and folder.rstrip("/") == candidate:
                return folder

    if name:
        for proj in raw_projects:
            if str(proj.get("name") or "").strip().lower() == name.lower():
                folder = extract_path(proj.get("folderURL"))
                if folder:
                    return folder

    if rel:
        suffix = "/" + rel
        for proj in raw_projects:
            folder = extract_path(proj.get("folderURL"))
            if folder and folder.rstrip("/").endswith(suffix):
                return folder

    return None


def match_title_index(items: list[dict[str, Any]], title: str) -> int | None:
    needle = title.strip().lower()
    if not needle:
        return None
    for idx, item in enumerate(items):
        if str(item.get("title") or "").strip().lower() == needle:
            return idx
    for idx, item in enumerate(items):
        if needle in str(item.get("title") or "").lower():
            return idx
    return None


def apply_mutations_to_disk(data_dir: Path, mutations: list[dict[str, Any]]) -> list[str]:
    """Apply pending mutations directly to Backstage JSON files when app is closed."""
    if not mutations:
        return []

    library = load_json(data_dir / "library-snapshot.json", {})
    root_path = extract_path(library.get("rootPath")) if isinstance(library, dict) else None
    raw_projects = (
        flatten_projects(library.get("folderTree", []))
        if isinstance(library, dict) and isinstance(library.get("folderTree"), list)
        else []
    )

    progress_path = data_dir / "project-progress.json"
    notes_path = data_dir / "project-notes.json"
    todos_path = data_dir / "project-todos.json"
    metadata_path = data_dir / "project-metadata.json"
    favorites_path = data_dir / "favorites.json"
    daily_focus_path = data_dir / "daily-focus.json"

    progress_map = load_json(progress_path, {})
    notes_map = load_json(notes_path, {})
    todos_map = load_json(todos_path, {})
    metadata_map = load_json(metadata_path, {})
    favorites_list = load_json(favorites_path, [])
    daily_focus = load_json(daily_focus_path, [])

    if not isinstance(progress_map, dict):
        progress_map = {}
    if not isinstance(notes_map, dict):
        notes_map = {}
    if not isinstance(todos_map, dict):
        todos_map = {}
    if not isinstance(metadata_map, dict):
        metadata_map = {}
    if not isinstance(favorites_list, list):
        favorites_list = []
    if not isinstance(daily_focus, list):
        daily_focus = []

    dirty = set()
    applied_ids: list[str] = []

    for mut in mutations:
        mut_id = mut.get("id")
        tool = mut.get("tool")
        if not isinstance(mut_id, str) or not mut_id:
            continue

        if tool == "update_project":
            proj_path = resolve_disk_project_path(mut, raw_projects, root_path)
            fields = mut.get("fields") or {}
            if not proj_path or not isinstance(fields, dict):
                applied_ids.append(mut_id)
                continue

            if "stage" in fields or "nextMove" in fields or "completionPercent" in fields:
                entry = progress_map.get(proj_path)
                if not isinstance(entry, dict):
                    entry = {"stage": 1, "nextMove": "", "sparkRating": 0, "isFocused": False, "stageChangedAt": iso_to_swift_date(mut.get("timestamp")) or 0}
                if "stage" in fields and fields["stage"] in STAGE_BY_TITLE:
                    new_stage = STAGE_BY_TITLE[fields["stage"]]
                    if entry.get("stage") != new_stage:
                        entry["stageChangedAt"] = iso_to_swift_date(mut.get("timestamp")) or entry.get("stageChangedAt", 0)
                    entry["stage"] = new_stage
                if "nextMove" in fields and isinstance(fields["nextMove"], str):
                    entry["nextMove"] = fields["nextMove"].strip()
                if "completionPercent" in fields:
                    if fields["completionPercent"] is None:
                        entry.pop("completionPercent", None)
                    else:
                        pct = normalize_completion_percent(fields["completionPercent"])
                        if pct is not None:
                            entry["completionPercent"] = pct
                progress_map[proj_path] = entry
                dirty.add("progress")

            if "notes" in fields and isinstance(fields["notes"], str):
                note_val = fields["notes"]
                if note_val == "":
                    notes_map.pop(proj_path, None)
                else:
                    notes_map[proj_path] = note_val
                dirty.add("notes")

            if "isFavourite" in fields and isinstance(fields["isFavourite"], bool):
                if fields["isFavourite"]:
                    if proj_path not in favorites_list:
                        favorites_list.append(proj_path)
                else:
                    favorites_list = [p for p in favorites_list if p.rstrip("/") != proj_path.rstrip("/")]
                dirty.add("favorites")

            meta_keys = {"rating", "priority", "clientName", "projectKind", "targetDeadline", "musicalKey"}
            if any(k in fields for k in meta_keys):
                meta = metadata_map.get(proj_path)
                if not isinstance(meta, dict):
                    meta = {}
                if "rating" in fields:
                    if fields["rating"] is None:
                        meta.pop("rating", None)
                    else:
                        meta["rating"] = fields["rating"]
                if "priority" in fields:
                    pval = fields["priority"]
                    if pval is None:
                        meta.pop("priority", None)
                    elif isinstance(pval, str) and pval.upper().startswith("P") and pval[1:].isdigit():
                        meta["priority"] = int(pval[1:])
                    elif isinstance(pval, int):
                        meta["priority"] = pval
                if "clientName" in fields:
                    if fields["clientName"] is None:
                        meta.pop("clientName", None)
                    else:
                        meta["clientName"] = fields["clientName"]
                if "projectKind" in fields:
                    if fields["projectKind"] is None:
                        meta.pop("projectKind", None)
                    else:
                        meta["projectKind"] = fields["projectKind"]
                if "targetDeadline" in fields:
                    if fields["targetDeadline"] is None:
                        meta.pop("targetDeadline", None)
                    else:
                        swift_ts = iso_to_swift_date(fields["targetDeadline"])
                        if swift_ts is not None:
                            meta["targetDeadline"] = swift_ts
                if "musicalKey" in fields:
                    if fields["musicalKey"] is None:
                        meta.pop("musicalKey", None)
                    else:
                        meta["musicalKey"] = fields["musicalKey"]
                metadata_map[proj_path] = meta
                dirty.add("metadata")

            applied_ids.append(mut_id)

        elif tool == "add_todo":
            proj_path = resolve_disk_project_path(mut, raw_projects, root_path)
            title = str(mut.get("title") or "").strip()
            if proj_path and title:
                items = todos_map.get(proj_path)
                if not isinstance(items, list):
                    items = []
                items.append(
                    {
                        "id": str(uuid.uuid4()).upper(),
                        "title": title,
                        "isCompleted": False,
                        "createdAt": iso_to_swift_date(mut.get("timestamp")) or (time.time() - APPLE_EPOCH_OFFSET),
                    }
                )
                todos_map[proj_path] = items
                dirty.add("todos")
            applied_ids.append(mut_id)

        elif tool == "complete_todo":
            proj_path = resolve_disk_project_path(mut, raw_projects, root_path)
            title = str(mut.get("title") or "").strip()
            completed = bool(mut.get("completed", True))
            if proj_path and title and isinstance(todos_map.get(proj_path), list):
                idx = match_title_index(todos_map[proj_path], title)
                if idx is not None:
                    todos_map[proj_path][idx]["isCompleted"] = completed
                    dirty.add("todos")
            applied_ids.append(mut_id)

        elif tool == "delete_todo":
            proj_path = resolve_disk_project_path(mut, raw_projects, root_path)
            title = str(mut.get("title") or "").strip()
            if proj_path and title and isinstance(todos_map.get(proj_path), list):
                idx = match_title_index(todos_map[proj_path], title)
                if idx is not None:
                    todos_map[proj_path].pop(idx)
                    dirty.add("todos")
            applied_ids.append(mut_id)

        elif tool == "add_daily_focus":
            title = str(mut.get("title") or "").strip()
            if title:
                proj_path = resolve_disk_project_path(mut, raw_projects, root_path) or ""
                daily_focus.append(
                    {
                        "id": str(uuid.uuid4()).upper(),
                        "title": title,
                        "projectPath": proj_path,
                        "createdAt": iso_to_swift_date(mut.get("timestamp")) or (time.time() - APPLE_EPOCH_OFFSET),
                    }
                )
                dirty.add("daily_focus")
            applied_ids.append(mut_id)

        elif tool == "complete_daily_focus":
            title = str(mut.get("title") or "").strip()
            completed = bool(mut.get("completed", True))
            if title:
                idx = match_title_index(daily_focus, title)
                if idx is not None:
                    if completed:
                        daily_focus[idx]["completedAt"] = (
                            iso_to_swift_date(mut.get("timestamp")) or (time.time() - APPLE_EPOCH_OFFSET)
                        )
                    else:
                        daily_focus[idx].pop("completedAt", None)
                    dirty.add("daily_focus")
            applied_ids.append(mut_id)

        else:
            applied_ids.append(mut_id)

    if "progress" in dirty:
        atomic_write_json(progress_path, progress_map)
    if "notes" in dirty:
        atomic_write_json(notes_path, notes_map)
    if "todos" in dirty:
        atomic_write_json(todos_path, todos_map)
    if "metadata" in dirty:
        atomic_write_json(metadata_path, metadata_map)
    if "favorites" in dirty:
        atomic_write_json(favorites_path, favorites_list)
    if "daily_focus" in dirty:
        atomic_write_json(daily_focus_path, daily_focus)

    return applied_ids


def reconcile_pending_mutations(
    data_dir: Path,
    sync_url: str,
    sync_token: str,
    app_running: bool | None = None,
) -> list[str]:
    """Pull pending mutations from Worker, apply locally (via app inbox or directly on disk),
    and return mutation IDs ready to be acknowledged.
    """
    inbox_path = data_dir / "grok-pending-inbox.json"
    applied_path = data_dir / "grok-applied-ids.json"

    try:
        remote_pending = fetch_pending_mutations(sync_url, sync_token)
    except (urllib.error.HTTPError, urllib.error.URLError):
        return []

    applied_ids = load_json(applied_path, [])
    if not isinstance(applied_ids, list):
        applied_ids = []
    applied_set = {x for x in applied_ids if isinstance(x, str)}

    existing_inbox = load_json(inbox_path, [])
    if not isinstance(existing_inbox, list):
        existing_inbox = []

    if not remote_pending and not existing_inbox:
        return []

    running = is_app_running() if app_running is None else app_running

    if not running:
        combined: list[dict[str, Any]] = []
        seen_ids: set[str] = set()
        for item in existing_inbox + remote_pending:
            mid = item.get("id") if isinstance(item, dict) else None
            if not isinstance(mid, str) or mid in applied_set or mid in seen_ids:
                continue
            seen_ids.add(mid)
            combined.append(item)

        if combined:
            newly_applied = apply_mutations_to_disk(data_dir, combined)
            for mid in newly_applied:
                if mid not in applied_set:
                    applied_ids.append(mid)
                    applied_set.add(mid)
            if len(applied_ids) > 500:
                applied_ids = applied_ids[-500:]
            atomic_write_json(applied_path, applied_ids)

        if inbox_path.exists():
            inbox_path.unlink(missing_ok=True)
    else:
        inbox_ids = {
            item.get("id") for item in existing_inbox if isinstance(item, dict) and isinstance(item.get("id"), str)
        }
        added = False
        for item in remote_pending:
            mid = item.get("id") if isinstance(item, dict) else None
            if not isinstance(mid, str) or mid in applied_set or mid in inbox_ids:
                continue
            existing_inbox.append(item)
            inbox_ids.add(mid)
            added = True

        if added:
            atomic_write_json(inbox_path, existing_inbox)

        # Wait briefly for GrokInboxApplier inside the running app to apply them.
        remote_ids = {
            item.get("id") for item in remote_pending if isinstance(item, dict) and isinstance(item.get("id"), str)
        }
        deadline = time.monotonic() + 4.5
        while remote_ids - applied_set and time.monotonic() < deadline:
            time.sleep(0.5)
            latest_applied = load_json(applied_path, [])
            if isinstance(latest_applied, list):
                applied_set = {x for x in latest_applied if isinstance(x, str)}

    return [
        item["id"]
        for item in remote_pending
        if isinstance(item, dict) and isinstance(item.get("id"), str) and item["id"] in applied_set
    ]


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
        if args.dry_run:
            snapshot = build_snapshot(args.data_dir)
            digest = snapshot_digest(snapshot)
            if args.out:
                args.out.write_text(json.dumps(snapshot, indent=2) + "\n", encoding="utf-8")
            summary = {
                "projects": len(snapshot["projects"]),
                "dailyFocus": len(snapshot["dailyFocus"]),
                "digest": digest[:12],
                "sampleProject": snapshot["projects"][0]["name"] if snapshot["projects"] else None,
            }
            print(json.dumps(summary, indent=2))
            return digest

        sync_url, sync_token = load_sync_config(args.config)
        if not sync_url or not sync_token:
            print(
                f"Missing syncUrl/syncToken. Set GROK_SYNC_URL & GROK_SYNC_TOKEN or run --init-config (config: {args.config}).",
                file=sys.stderr,
            )
            raise SystemExit(2)

        ack_ids = reconcile_pending_mutations(args.data_dir, sync_url, sync_token)
        snapshot = build_snapshot(args.data_dir)
        digest = snapshot_digest(snapshot)

        if args.out:
            args.out.write_text(json.dumps(snapshot, indent=2) + "\n", encoding="utf-8")

        if last_digest == digest and not ack_ids:
            return digest

        try:
            res = upload_snapshot(sync_url, sync_token, snapshot, ack_mutation_ids=ack_ids)
            acked = res.get("ackedCount", 0)
            print(f"[{snapshot['syncedAt']}] Synced {res.get('projectCount')} projects (acked {acked})")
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
