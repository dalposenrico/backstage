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

STAGE_TITLES = {
    1: "Idea / Loop",
    2: "Structure",
    3: "Full Track",
    4: "Mix",
    5: "Done",
    6: "Master",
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


def build_snapshot(data_dir: Path = DEFAULT_DATA_DIR, now: dt.datetime | None = None) -> dict[str, Any]:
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

        sanitized_projects.append(
            {
                "name": name,
                "relativePath": rel_path,
                "isFavourite": bool(folder_path and folder_path in favorites_set),
                "stage": stage_title,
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
                "latestModification": parse_swift_date(proj.get("latestModification")),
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

    return {
        "version": 1,
        "syncedAt": synced_at,
        "libraryUpdatedAt": library_updated_at,
        "projects": sanitized_projects,
        "dailyFocus": daily_focus,
    }


def snapshot_digest(snapshot: dict[str, Any]) -> str:
    # Exclude syncedAt so identical data doesn't trigger redundant uploads.
    stable = {
        "version": snapshot.get("version"),
        "libraryUpdatedAt": snapshot.get("libraryUpdatedAt"),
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
