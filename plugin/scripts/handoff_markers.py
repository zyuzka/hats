"""The save markers of sessions, the handed files and whether the handoff is on.

Part of handoff.py, which holds the contract of the whole hook."""
import json
import os
import re
from datetime import datetime, timedelta, timezone

from handoff_consts import MARKER_FIELDS, SESSION_ID, SHOWN_AGE
from handoff_files import usable
from handoff_paths import allowed_note, config_root, state_dir
from handoff_secrets import get_topic_withheld
from hats_common import find_keep_days, write_text_whole


def checked_markers():
    out = []
    for marker in load_markers():
        kept = allowed_note(marker["note"], marker["cwd"])
        if kept is not None:
            marker["note"] = kept
            out.append(marker)
    return out


def marker_file(pid, started):
    return f"{pid}-{re.sub(r'[^0-9A-Za-z]+', '-', started).strip('-')}.json"


def is_marker_shape(marker):
    return (
        isinstance(marker, dict)
        and all(isinstance(marker.get(k), t) and not isinstance(marker.get(k), bool) for k, t in MARKER_FIELDS.items())
        and all(usable(marker[k]) for k in ("started", "cwd", "note"))
    )


def load_markers():
    folder = state_dir()
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return []
    markers = []
    for name in names:
        if not name.endswith(".json"):
            continue
        path = os.path.join(folder, name)
        try:
            with open(path, encoding="utf-8") as f:
                marker = json.load(f)
        except (OSError, ValueError, RecursionError):
            continue
        if not is_marker_shape(marker):
            continue
        if not isinstance(marker.get("session"), str) or not SESSION_ID.fullmatch(marker["session"]):
            marker.pop("session", None)
        marker["topic"] = get_topic_withheld(marker["topic"])
        marker["_path"] = path
        markers.append(marker)
    return markers


def handed_file(marker):
    return marker["_path"][:-len(".json")] + ".handed"


def get_ended_file(marker_path):
    return marker_path[:-len(".json")] + ".ended"


def handed_key(marker):
    return f"{marker['saved_at']}|{marker['note']}"


def handed_session(marker):
    try:
        with open(handed_file(marker), encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict) or data.get("key") != handed_key(marker):
        return None
    session = data.get("session")
    return session if isinstance(session, str) else None


def record_handed(marker, session):
    path = handed_file(marker)
    try:
        write_text_whole(
            os.path.dirname(path),
            os.path.basename(path),
            json.dumps({"key": handed_key(marker), "session": session}, ensure_ascii=False),
        )
    except (OSError, ValueError):
        pass


def session_id(data):
    value = data.get("session_id")
    return value if isinstance(value, str) and SESSION_ID.fullmatch(value) else None


def saved_time(marker):
    try:
        return datetime.strptime(marker["saved_at"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
    except ValueError:
        return None


def get_shown_age():
    days = find_keep_days()

    return SHOWN_AGE if days is None else timedelta(days=days)


def registered(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return False
    hooks = data.get("hooks") if isinstance(data, dict) else None
    groups = hooks.get("SessionStart") if isinstance(hooks, dict) else None
    for group in groups if isinstance(groups, list) else ():
        entries = group.get("hooks") if isinstance(group, dict) else None
        for entry in entries if isinstance(entries, list) else ():
            command = entry.get("command") if isinstance(entry, dict) else None
            if isinstance(command, str) and "handoff.py" in command and "start" in command:
                return True
    return False


def find_plugin_hooks():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if not os.path.isfile(os.path.join(root, ".claude-plugin", "plugin.json")):
        return ()
    return (
        os.path.join(root, "hooks", "hooks.json"),
    )


def enabled(cwd):
    return any(registered(path) for path in (
        os.path.join(cwd, ".claude", "settings.local.json"),
        os.path.join(cwd, ".claude", "settings.json"),
        os.path.join(config_root(), "settings.json"),
    ) + find_plugin_hooks())
