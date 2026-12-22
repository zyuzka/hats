"""The records of the notes that `new` created: state/handoff/created/<sha256 of the note's real path>.json.

Part of handoff.py, which holds the contract of the whole hook."""
import json
import os
import re
import time
from datetime import datetime, timezone

from handoff_consts import CREATED_FOLDER, CREATED_LIMIT, NOTE_KEY, NOTE_NAME, STAMP
from handoff_files import get_folder_kind, get_small_json, remove_quietly
from handoff_marks import get_note_key, is_key_of, is_stamp
from handoff_paths import get_saves_path, in_memory, is_notes_file, is_service_name, state_dir
from handoff_runlog import write_trace
from hats_common import write_text_whole

SHA256 = re.compile(r"[0-9a-f]{64}")


def get_created_folder():
    return os.path.join(state_dir(), CREATED_FOLDER)


def get_created_path(key):
    return os.path.join(get_created_folder(), key + ".json")


def is_created_shape(data, key):
    if not isinstance(data, dict) or not is_key_of(data.get("note"), key) or not is_stamp(data.get("created_at")):
        return False
    if "saved_at" not in data or "sha256" not in data:
        return False
    saved_at, sha = data["saved_at"], data["sha256"]
    if saved_at is None and sha is None:
        return True

    return is_stamp(saved_at) and isinstance(sha, str) and SHA256.fullmatch(sha) is not None


def get_created_record(key):
    state, data = get_small_json(get_created_path(key), CREATED_LIMIT)
    if state != "ok":
        return state, None
    if not is_created_shape(data, key):
        return "bad", None

    return "ok", data


def find_created_keys():
    kind = get_folder_kind(get_created_folder())
    if kind != "folder":
        return [] if kind == "absent" else None
    try:
        names = sorted(os.listdir(get_created_folder()))
    except OSError:
        return None

    return [name[:-len(".json")] for name in names if name.endswith(".json") and NOTE_KEY.fullmatch(name[:-len(".json")])]


def set_created_record(record):
    folder = get_created_folder()
    try:
        os.makedirs(folder, 0o700, exist_ok=True)
        if get_folder_kind(folder) != "folder":
            return "created-not-folder"
        write_text_whole(folder, get_note_key(record["note"]) + ".json", json.dumps(record))
    except (OSError, ValueError) as error:
        return type(error).__name__

    return None


def create_created_record(real):
    return set_created_record({
        "note": real,
        "created_at": datetime.now(timezone.utc).strftime(STAMP),
        "saved_at": None,
        "sha256": None,
    })


def set_saved_record(real, marker):
    state, record = get_created_record(get_note_key(real))
    if state == "absent":
        return None
    if state != "ok":
        return state

    return set_created_record(dict(record, saved_at=marker["saved_at"], sha256=marker["sha256"]))


def remove_created_record(key):
    remove_quietly(get_created_path(key))


def is_use_announced():
    try:
        os.makedirs(state_dir(), exist_ok=True)
        fd = os.open(
            get_saves_path(),
            os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK,
            0o600,
        )
    except OSError:
        return False
    try:
        os.utime(fd)
    except OSError:
        return False
    finally:
        os.close(fd)

    return True


def set_note_time(command, real):
    try:
        os.utime(real)
    except OSError as error:
        write_trace({"command": command, "outcome": "note-time-not-set", "error": type(error).__name__}, time.monotonic())


def is_created_place(note):
    name = os.path.basename(note)

    return (
        NOTE_NAME.fullmatch(name) is not None
        and not is_service_name(name)
        and os.path.realpath(note) == note
        and (in_memory(note) or is_notes_file(note))
    )
