#!/usr/bin/env python3
"""Local runtime for the NoahOS YouTube-to-Obsidian workflow.

This helper deliberately owns retrieval and mechanical control-file updates only.
Notes are written by the scheduled workflow after the full transcript is reviewed.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import sys
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional


WORKSPACE = Path(os.environ.get("NOAHOS_WORKSPACE", str(Path.home() / "Library/Mobile Documents/com~apple~CloudDocs/NoahOS"))).expanduser()
TASKS = WORKSPACE / "Areas/NoahOS/Tasks"
CHANNELS_PATH = TASKS / "YouTube Channels.md"
CATALOG_PATH = TASKS / "youtube-channel-catalog.json"
CATALOG_VIEW_PATH = TASKS / "YouTube Channel Catalog.md"
UNSORTED_PATH = WORKSPACE / "Unsorted"
WORK_PATH = Path(os.environ.get("NOAHOS_YOUTUBE_CACHE", str(Path.home() / "Library/Caches/NoahOS/youtube-sync"))).expanduser()


def emit(value: Any) -> None:
    print(json.dumps(value, ensure_ascii=False, indent=2))


def read_json(path: Path) -> Dict[str, Any]:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def write_json(path: Path, value: Dict[str, Any]) -> None:
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def normalized_terms(value: str) -> List[str]:
    """Return the editable semicolon-separated channel terms in a stable form."""
    terms: List[str] = []
    for raw_term in value.split(";"):
        term = " ".join(raw_term.split()).casefold()
        if term and term not in terms:
            terms.append(term)
    return terms


def channel_filter_signature(include_terms: List[str], exclude_terms: List[str]) -> str:
    """Identify the filter configuration used to make a skip decision."""
    return json.dumps(
        {"include": include_terms, "exclude": exclude_terms},
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
    )


def active_channels() -> List[Dict[str, Any]]:
    text = CHANNELS_PATH.read_text(encoding="utf-8")
    match = re.search(r"^## Active\s*$([\s\S]*?)(?=^## |\Z)", text, re.MULTILINE)
    if not match:
        raise RuntimeError("No Active section was found in YouTube Channels.md")
    active = match.group(1)
    table_lines = [line for line in active.splitlines() if line.lstrip().startswith("|")]
    if len(table_lines) < 2:
        raise RuntimeError("The Active section needs a channel table")

    headers = [cell.strip().casefold() for cell in table_lines[0].strip().strip("|").split("|")]
    try:
        name_index = headers.index("channel")
        url_index = headers.index("url")
    except ValueError as error:
        raise RuntimeError("The Active channel table needs Channel and URL columns") from error
    include_index = headers.index("include") if "include" in headers else None
    exclude_index = headers.index("exclude") if "exclude" in headers else None

    channels: List[Dict[str, Any]] = []
    for line in table_lines[2:]:
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if len(cells) != len(headers):
            continue
        name = cells[name_index]
        channel_url = cells[url_index]
        if not name or not re.match(r"^https?://", channel_url):
            continue
        include_terms = normalized_terms(cells[include_index]) if include_index is not None else []
        exclude_terms = normalized_terms(cells[exclude_index]) if exclude_index is not None else []
        channels.append({
            "name": name,
            "channel_url": channel_url,
            "include_terms": include_terms,
            "exclude_terms": exclude_terms,
            "filter_signature": channel_filter_signature(include_terms, exclude_terms),
        })
    if not channels:
        raise RuntimeError("No active YouTube channels were found in YouTube Channels.md")
    return channels


def processed_video_ids(catalog: Dict[str, Any]) -> set[str]:
    return {
        str(episode["video_id"])
        for channel in catalog.get("channels", [])
        for episode in channel.get("episodes", [])
        if episode.get("status") == "processed" and episode.get("video_id")
    }


def processed_videos(catalog: Dict[str, Any]) -> List[Dict[str, Any]]:
    records: List[Dict[str, Any]] = []
    for channel in catalog.get("channels", []):
        for episode in channel.get("episodes", []):
            if episode.get("status") != "processed":
                continue
            records.append({
                "channel_name": channel.get("name", ""),
                "video_title": episode.get("title", episode.get("video_id", "")),
                "video_id": episode.get("video_id", ""),
                "video_url": episode.get("video_url", ""),
                "processed": episode.get("processed", ""),
                "note_path": episode.get("note_path", ""),
            })
    return records


def catalog_channel(catalog: Dict[str, Any], name: str, channel_url: str) -> Dict[str, Any]:
    for channel in catalog.setdefault("channels", []):
        if channel.get("name") == name:
            if channel_url:
                channel["channel_url"] = channel_url
            return channel
    channel = {
        "name": name,
        "channel_url": channel_url,
        "episode_count": 0,
        "retrieval_limit": 2000,
        "possibly_truncated": False,
        "episodes": [],
    }
    catalog["channels"].append(channel)
    return channel


def apply_channel_filters(catalog_channel_record: Dict[str, Any], source_channel: Dict[str, Any]) -> None:
    """Copy current table controls into the catalog and reopen stale filtered skips."""
    current_signature = source_channel["filter_signature"]
    previous_signature = catalog_channel_record.get("filter_signature")
    if previous_signature != current_signature:
        for episode in catalog_channel_record.get("episodes", []):
            if episode.get("status") == "filtered_out":
                episode["status"] = "unreviewed"
                for key in ("filtered_on", "filter_reason", "filter_signature"):
                    episode.pop(key, None)
    catalog_channel_record["include_terms"] = source_channel["include_terms"]
    catalog_channel_record["exclude_terms"] = source_channel["exclude_terms"]
    catalog_channel_record["filter_signature"] = current_signature


def update_catalog_summary(catalog: Dict[str, Any]) -> None:
    episodes = [episode for channel in catalog.get("channels", []) for episode in channel.get("episodes", [])]
    catalog["version"] = 3
    catalog["last_updated"] = datetime.now(timezone.utc).isoformat()
    catalog["purpose"] = "Complete active-channel catalog and processed-note ledger for YouTube-to-Obsidian."
    catalog["summary"] = {
        "channel_count": len(catalog.get("channels", [])),
        "episode_count": len(episodes),
        "processed": sum(episode.get("status") == "processed" for episode in episodes),
        "in_workspace_untracked": sum(episode.get("status") == "in_workspace_untracked" for episode in episodes),
        "unreviewed": sum(episode.get("status") == "unreviewed" for episode in episodes),
        "filtered_out": sum(episode.get("status") == "filtered_out" for episode in episodes),
    }


def load_catalog() -> Dict[str, Any]:
    catalog = read_json(CATALOG_PATH) if CATALOG_PATH.exists() else {"version": 3, "channels": []}
    active = active_channels()
    for channel in active:
        record = catalog_channel(catalog, channel["name"], channel["channel_url"])
        apply_channel_filters(record, channel)
    update_catalog_summary(catalog)
    return catalog


def video_id_from(value: str) -> str:
    value = value.strip()
    if re.fullmatch(r"[A-Za-z0-9_-]{11}", value):
        return value
    patterns = [r"[?&]v=([A-Za-z0-9_-]{11})", r"youtu\.be/([A-Za-z0-9_-]{11})", r"/shorts/([A-Za-z0-9_-]{11})"]
    for pattern in patterns:
        match = re.search(pattern, value)
        if match:
            return match.group(1)
    raise ValueError(f"Could not determine a YouTube video ID from: {value}")


def vtt_timestamp(seconds: float) -> str:
    milliseconds = max(0, int(round(seconds * 1000)))
    hours, remainder = divmod(milliseconds, 3_600_000)
    minutes, remainder = divmod(remainder, 60_000)
    whole_seconds, milliseconds = divmod(remainder, 1000)
    return f"{hours:02}:{minutes:02}:{whole_seconds:02}.{milliseconds:03}"


def nonempty(path: Path) -> bool:
    return path.is_file() and path.stat().st_size > 100


def cached_vtt(video_id: str) -> Optional[Path]:
    matches = sorted(WORK_PATH.glob(f"{video_id}*.vtt"), key=lambda path: path.stat().st_mtime, reverse=True)
    return next((path for path in matches if nonempty(path)), None)


def import_ytdlp() -> Any:
    try:
        import yt_dlp  # type: ignore
    except ImportError as error:
        raise RuntimeError("yt-dlp is not installed in the YouTube sync virtual environment") from error
    return yt_dlp


def fetch_with_ytdlp(video_url: str, video_id: str) -> Optional[Path]:
    yt_dlp = import_ytdlp()
    WORK_PATH.mkdir(parents=True, exist_ok=True)
    options = {
        "skip_download": True,
        "writesubtitles": True,
        "writeautomaticsub": True,
        "subtitleslangs": ["en.*", "en"],
        "subtitlesformat": "vtt/best",
        "outtmpl": str(WORK_PATH / "%(id)s.%(ext)s"),
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
    }
    with yt_dlp.YoutubeDL(options) as downloader:
        downloader.extract_info(video_url, download=True)
    return cached_vtt(video_id)


def fetch_with_transcript_api(video_id: str) -> Optional[Path]:
    try:
        from youtube_transcript_api import YouTubeTranscriptApi  # type: ignore
    except ImportError as error:
        raise RuntimeError("youtube-transcript-api is not installed in the YouTube sync virtual environment") from error
    transcript = YouTubeTranscriptApi().fetch(video_id, languages=["en"])
    snippets = list(transcript)
    if not snippets:
        return None
    WORK_PATH.mkdir(parents=True, exist_ok=True)
    destination = WORK_PATH / f"{video_id}.en.vtt"
    lines = ["WEBVTT", ""]
    for index, snippet in enumerate(snippets, start=1):
        start = float(snippet.start)
        duration = float(snippet.duration)
        text = str(snippet.text).replace("\n", " ").strip()
        if not text:
            continue
        lines.extend([str(index), f"{vtt_timestamp(start)} --> {vtt_timestamp(start + duration)}", text, ""])
    destination.write_text("\n".join(lines), encoding="utf-8")
    return destination if nonempty(destination) else None


def fetch_transcript(value: str) -> Dict[str, Any]:
    video_id = video_id_from(value)
    video_url = f"https://www.youtube.com/watch?v={video_id}"
    existing = cached_vtt(video_id)
    if existing:
        return {"video_id": video_id, "vtt_path": str(existing), "method": "cache"}
    failures: List[str] = []
    try:
        downloaded = fetch_with_ytdlp(video_url, video_id)
        if downloaded:
            return {"video_id": video_id, "vtt_path": str(downloaded), "method": "yt-dlp"}
        failures.append("yt-dlp returned no usable English VTT")
    except Exception as error:  # The configured fallback is part of the workflow.
        failures.append(f"yt-dlp: {error}")
    try:
        downloaded = fetch_with_transcript_api(video_id)
        if downloaded:
            return {"video_id": video_id, "vtt_path": str(downloaded), "method": "youtube-transcript-api"}
        failures.append("youtube-transcript-api returned no transcript")
    except Exception as error:
        failures.append(f"youtube-transcript-api: {error}")
    raise RuntimeError("Transcript retrieval failed. " + " | ".join(failures))


def channel_entries(channel_url: str, limit: Optional[int] = None) -> List[Dict[str, Any]]:
    yt_dlp = import_ytdlp()
    # `True` keeps channel discovery flat. The string form can trigger a
    # per-video page reload on current YouTube channel feeds.
    options: Dict[str, Any] = {"extract_flat": True, "quiet": True, "no_warnings": True}
    if limit:
        options["playlistend"] = limit
    with yt_dlp.YoutubeDL(options) as downloader:
        info = downloader.extract_info(channel_url.rstrip("/") + "/videos", download=False)
    raw_entries = info.get("entries") or []
    entries: List[Dict[str, Any]] = []
    for raw in raw_entries:
        if not raw or not raw.get("id"):
            continue
        video_id = str(raw["id"])
        entries.append({
            "video_id": video_id,
            "title": str(raw.get("title") or video_id),
            "video_url": f"https://www.youtube.com/watch?v={video_id}",
            "published": raw.get("upload_date") or raw.get("release_date"),
        })
    return entries


def unavailable_video_ids(catalog: Dict[str, Any]) -> set[str]:
    return {
        str(episode["video_id"])
        for channel in catalog.get("channels", [])
        for episode in channel.get("episodes", [])
        if episode.get("status") in {"processed", "filtered_out", "in_workspace_untracked"} and episode.get("video_id")
    }


def candidate_filter_fields(channel: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "include_terms": channel.get("include_terms", []),
        "exclude_terms": channel.get("exclude_terms", []),
        "filter_signature": channel.get("filter_signature", channel_filter_signature([], [])),
    }


def current_candidates() -> List[Dict[str, Any]]:
    catalog = load_catalog()
    unavailable = unavailable_video_ids(catalog)
    candidates: List[Dict[str, Any]] = []
    for channel in active_channels():
        for episode in channel_entries(channel["channel_url"], limit=12):
            if episode["video_id"] not in unavailable:
                candidates.append({
                    **episode,
                    "channel_name": channel["name"],
                    "candidate_type": "current_feed",
                    **candidate_filter_fields(channel),
                })
    return candidates


def backlog_candidates() -> List[Dict[str, Any]]:
    catalog = load_catalog()
    active = [channel["name"] for channel in active_channels()]
    unavailable = unavailable_video_ids(catalog)
    active_by_name = {channel["name"]: channel for channel in active_channels()}
    result: List[Dict[str, Any]] = []
    for channel in catalog.get("channels", []):
        if channel.get("name") not in active:
            continue
        episode = next((
            item for item in channel.get("episodes", [])
            if item.get("status") == "unreviewed" and item.get("video_id") not in unavailable
        ), None)
        if episode:
            result.append({
                "channel_name": channel["name"],
                "video_id": episode["video_id"],
                "title": episode["title"],
                "video_url": episode["video_url"],
                "published": episode.get("published"),
                "candidate_type": "historical_backfill",
                **candidate_filter_fields(active_by_name[channel["name"]]),
            })
    return result


def queue() -> Dict[str, Any]:
    current = current_candidates()
    selected = current[:2]
    if len(selected) < 2:
        used_channels = {item["channel_name"] for item in selected}
        selected_ids = {item["video_id"] for item in selected}
        backlog = [item for item in backlog_candidates() if item["video_id"] not in selected_ids]
        backlog.sort(key=lambda item: (item["channel_name"] in used_channels, item["channel_name"]))
        selected.extend(backlog[: 2 - len(selected)])
    return {
        "selected": selected,
        "current_candidates": current,
        "limit": 2,
        "filtering": "Apply each candidate's include_terms and exclude_terms before creating a note. Empty include_terms permits all topics; exclude_terms always wins.",
    }


def inventory_row(video: Dict[str, Any]) -> str:
    title = str(video.get("video_title") or video.get("title") or video.get("video_id")).replace("|", "\\|")
    note_path = str(video.get("note_path") or "")
    if not note_path or not Path(note_path).is_file():
        return f"| {video.get('channel_name', '')} | {title} | Missing from current workspace |"
    relative = note_path.split("/NoahOS/", 1)[-1].removesuffix(".md")
    return f"| {video.get('channel_name', '')} | {title} | [[{relative}]] |"


def refresh_workspace_inventory() -> Dict[str, Any]:
    catalog = load_catalog()
    videos = processed_videos(catalog)
    missing_count = sum(1 for video in videos if not video.get("note_path") or not Path(video["note_path"]).is_file())
    rows = ["| Channel | Episode | Workspace note |", "| --- | --- | --- |"]
    for channel in active_channels():
        channel_videos = [video for video in videos if video.get("channel_name") == channel["name"]]
        rows.extend(inventory_row(video) for video in reversed(channel_videos))
    filter_rows = ["| Channel | Include | Exclude |", "| --- | --- | --- |"]
    for channel in active_channels():
        include = "; ".join(channel.get("include_terms", [])) or "All topics"
        exclude = "; ".join(channel.get("exclude_terms", [])) or "None"
        filter_rows.append(f"| {channel['name']} | {include} | {exclude} |")
    body = "\n".join([
        "---",
        "description: \"Generated reference for YouTube sources, completed workspace notes, and backlog status.\"",
        "---",
        "# YouTube Channel Catalog",
        "",
        "This generated catalog is the readable view of `youtube-channel-catalog.json`, the single operational record for the YouTube sync. `YouTube Channels.md` is the source of truth for which channels are active.",
        "",
        "## Catalog Status",
        "",
        f"- Active channels: {len(active_channels())}",
        f"- Previously processed videos: {len(videos)}",
        f"- Notes found in current workspace: {len(videos) - missing_count}",
        f"- Previously processed notes missing from current workspace: {missing_count}",
        f"- Unreviewed historical entries: {catalog.get('summary', {}).get('unreviewed', 0)}",
        f"- Filtered out under current channel controls: {catalog.get('summary', {}).get('filtered_out', 0)}",
        f"- Last updated: {catalog.get('last_updated', '')}",
        "",
        "## Active Channel Filters",
        "",
        "These generated values come from `YouTube Channels.md`. A blank Include field permits all topics; Exclude always takes priority.",
        "",
        *filter_rows,
        "",
        "## Workspace Inventory",
        "",
        "Previously processed videos from active channels. Missing notes remain recorded for deduplication and are not automatically reprocessed. This table is generated from the operational catalog.",
        "",
        *rows,
        "",
    ])
    CATALOG_VIEW_PATH.write_text(body, encoding="utf-8")
    write_json(CATALOG_PATH, catalog)
    return {"inventory_path": str(CATALOG_VIEW_PATH), "completed_video_count": len(videos)}


def workspace_video_ids() -> set[str]:
    pattern = re.compile(r"(?:youtu\.be/|[?&]v=)([A-Za-z0-9_-]{11})")
    found: set[str] = set()
    for path in WORKSPACE.rglob("*.md"):
        try:
            match = pattern.search(path.read_text(encoding="utf-8", errors="ignore"))
        except OSError:
            continue
        if match:
            found.add(match.group(1))
    return found


def audit_channel_history(channel_name: Optional[str]) -> Dict[str, Any]:
    previous = load_catalog()
    processed_ids = processed_video_ids(previous)
    known_in_workspace = workspace_video_ids()
    previous_by_name = {channel.get("name"): channel for channel in previous.get("channels", [])}
    results = []
    for channel in active_channels():
        if channel_name and channel["name"] != channel_name:
            continue
        prior_episodes = {
            episode.get("video_id"): episode
            for episode in previous_by_name.get(channel["name"], {}).get("episodes", [])
            if episode.get("video_id")
        }
        episodes = []
        for item in channel_entries(channel["channel_url"]):
            prior = prior_episodes.get(item["video_id"], {})
            if prior.get("status") == "filtered_out" and prior.get("filter_signature") == channel["filter_signature"]:
                item.update({
                    "status": "filtered_out",
                    "filtered_on": prior.get("filtered_on"),
                    "filter_reason": prior.get("filter_reason"),
                    "filter_signature": prior.get("filter_signature"),
                })
            else:
                item["status"] = "processed" if item["video_id"] in processed_ids else "in_workspace_untracked" if item["video_id"] in known_in_workspace else "unreviewed"
                if item["status"] == "processed":
                    for key in ("note_path", "processed"):
                        if key in prior:
                            item[key] = prior[key]
            episodes.append(item)
        seen = {item["video_id"] for item in episodes}
        episodes.extend(item for video_id, item in prior_episodes.items() if video_id not in seen)
        results.append({
            "name": channel["name"],
            "channel_url": channel["channel_url"],
            "include_terms": channel["include_terms"],
            "exclude_terms": channel["exclude_terms"],
            "filter_signature": channel["filter_signature"],
            "episode_count": len(episodes),
            "retrieval_limit": 2000,
            "possibly_truncated": False,
            "episodes": episodes,
        })
    merged = []
    audited_names = {item["name"] for item in results}
    for channel in previous_by_name.values():
        if channel.get("name") not in audited_names:
            merged.append(channel)
    merged.extend(results)
    catalog = {"version": 3, "channels": merged}
    update_catalog_summary(catalog)
    write_json(CATALOG_PATH, catalog)
    return catalog["summary"]


def mark_processed(args: argparse.Namespace) -> Dict[str, Any]:
    catalog = load_catalog()
    active = {channel["name"] for channel in active_channels()}
    if args.channel not in active:
        raise ValueError(f"{args.channel} is not an active channel")
    video_id = video_id_from(args.video_id)
    if video_id in processed_video_ids(catalog):
        raise ValueError(f"{video_id} is already present in the processed ledger")
    processed = args.processed or date.today().isoformat()
    record = {
        "channel_name": args.channel,
        "video_title": args.title,
        "video_id": video_id,
        "video_url": args.url or f"https://www.youtube.com/watch?v={video_id}",
        "processed": processed,
        "note_path": args.note_path,
    }
    channel_url = next((channel["channel_url"] for channel in active_channels() if channel["name"] == args.channel), "")
    channel = catalog_channel(catalog, args.channel, channel_url)
    episode = next((item for item in channel["episodes"] if item.get("video_id") == video_id), None)
    if episode is None:
        episode = {"video_id": video_id}
        channel["episodes"].append(episode)
    episode.update({
        "title": record["video_title"],
        "video_url": record["video_url"],
        "status": "processed",
        "note_path": record["note_path"],
        "processed": processed,
    })
    for key in ("filtered_on", "filter_reason", "filter_signature"):
        episode.pop(key, None)
    channel["episode_count"] = len(channel["episodes"])
    update_catalog_summary(catalog)
    write_json(CATALOG_PATH, catalog)
    return record


def mark_filtered(args: argparse.Namespace) -> Dict[str, Any]:
    """Record a candidate intentionally excluded by the current channel controls."""
    catalog = load_catalog()
    active_by_name = {channel["name"]: channel for channel in active_channels()}
    if args.channel not in active_by_name:
        raise ValueError(f"{args.channel} is not an active channel")
    video_id = video_id_from(args.video_id)
    channel_source = active_by_name[args.channel]
    channel = catalog_channel(catalog, args.channel, channel_source["channel_url"])
    apply_channel_filters(channel, channel_source)
    episode = next((item for item in channel["episodes"] if item.get("video_id") == video_id), None)
    if episode is None:
        episode = {"video_id": video_id}
        channel["episodes"].append(episode)
    if episode.get("status") == "processed":
        raise ValueError(f"{video_id} is already present in the processed ledger")
    filtered_on = args.filtered_on or date.today().isoformat()
    episode.update({
        "title": args.title,
        "video_url": args.url or f"https://www.youtube.com/watch?v={video_id}",
        "status": "filtered_out",
        "filtered_on": filtered_on,
        "filter_reason": args.reason,
        "filter_signature": channel_source["filter_signature"],
    })
    for key in ("note_path", "processed"):
        episode.pop(key, None)
    channel["episode_count"] = len(channel["episodes"])
    update_catalog_summary(catalog)
    write_json(CATALOG_PATH, catalog)
    return {
        "channel_name": args.channel,
        "video_id": video_id,
        "status": "filtered_out",
        "filter_reason": args.reason,
    }


def parser() -> argparse.ArgumentParser:
    result = argparse.ArgumentParser(description=__doc__)
    commands = result.add_subparsers(dest="command", required=True)
    transcript = commands.add_parser("fetch-transcript", help="Fetch an English VTT or return the cached VTT")
    transcript.add_argument("video", help="YouTube URL or eleven-character video ID")
    commands.add_parser("queue", help="List up to two candidates without mutating queue state")
    commands.add_parser("refresh-workspace-inventory", help="Refresh the readable inventory from the processed ledger")
    audit = commands.add_parser("audit-channel-history", help="Refresh the full channel catalog; this is the only command that scans the workspace")
    audit.add_argument("--channel", help="Optional exact active channel name")
    mark = commands.add_parser("mark-processed", help="Record a completed note in the processed-video ledger")
    mark.add_argument("--channel", required=True)
    mark.add_argument("--video-id", required=True)
    mark.add_argument("--title", required=True)
    mark.add_argument("--note-path", required=True)
    mark.add_argument("--url")
    mark.add_argument("--processed")
    filtered = commands.add_parser("mark-filtered", help="Record a candidate excluded by the current channel Include or Exclude controls")
    filtered.add_argument("--channel", required=True)
    filtered.add_argument("--video-id", required=True)
    filtered.add_argument("--title", required=True)
    filtered.add_argument("--reason", required=True)
    filtered.add_argument("--url")
    filtered.add_argument("--filtered-on")
    return result


def main() -> int:
    args = parser().parse_args()
    try:
        if args.command == "fetch-transcript":
            emit(fetch_transcript(args.video))
        elif args.command == "queue":
            emit(queue())
        elif args.command == "refresh-workspace-inventory":
            emit(refresh_workspace_inventory())
        elif args.command == "audit-channel-history":
            emit(audit_channel_history(args.channel))
        elif args.command == "mark-processed":
            emit(mark_processed(args))
        elif args.command == "mark-filtered":
            emit(mark_filtered(args))
        return 0
    except Exception as error:
        print(f"youtube_sync_helper: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
