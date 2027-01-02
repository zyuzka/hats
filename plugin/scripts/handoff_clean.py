"""Removing the notes older than the term set in Hats, at the end of the start hook.

Every condition has to hold, and anything unread or unsure keeps the note. The processes are asked about
before the locks: under them only answers already given count, and a process not asked about keeps the note.

Part of handoff.py, which holds the contract of the whole hook."""
import hashlib
import os
import re
import stat
import time
from datetime import datetime, timedelta, timezone

import handoff_state
from handoff_clock import test_pause, testing
from handoff_consts import (
    CLEAN_BUDGET_S,
    CLEAN_FIRST_SHARE,
    CLEAN_LIMIT,
    MARKER_LIMIT,
    MEMORY_NAME,
    MEMORY_SIZE_LIMIT,
    READER_LIMIT,
    RECENT_USE_S,
    SOURCE_SIZE_LIMIT,
    STAMP,
    TAKEN_LIMIT,
)
from handoff_created import find_created_keys, get_created_record, is_created_place, remove_created_record
from handoff_files import get_regular_bytes, get_small_json, get_small_text
from handoff_index import get_index_lock, remove_index_entry, restore_index
from handoff_markers import is_marker_shape
from handoff_marks import get_mark_path, get_note_key, get_taken_kind, is_mark_shape, is_reader
from handoff_paths import get_saves_path, in_memory, state_dir
from handoff_proc import get_pid_state, get_verdict
from handoff_taken import get_taken_lock
from hats_common import find_keep_days

UNREAD = object()


def get_clean_budget():
    if testing() and os.environ.get("HANDOFF_TEST_CLEAN_BUDGET"):
        return float(os.environ["HANDOFF_TEST_CLEAN_BUDGET"])

    return CLEAN_BUDGET_S


def clean_notes(seen, listed):
    deadline = handoff_state.deadline
    try:
        set_cleaned(seen, listed, min(deadline, time.monotonic() + get_clean_budget()))
    except Exception as error:
        seen["clean_error"] = type(error).__name__
    finally:
        handoff_state.deadline = deadline


def set_cleaned(
    seen,
    listed,
    until,
):
    keys = find_created_keys()
    if keys is None:
        seen["clean"] = "records-unreadable"
        return
    if not keys:
        return
    days = find_keep_days()
    if days is None:
        seen["clean"] = "no-term"
        return
    stamp = get_saves_stamp()
    if stamp is not None and time.time() - stamp / 1e9 < RECENT_USE_S:
        seen["clean"] = "recent-use"
        return
    handoff_state.deadline = until
    began = time.monotonic()
    run = {
        "now": datetime.now(timezone.utc),
        "days": days,
        "age": timedelta(days=days),
        "until": began + (until - began) * CLEAN_FIRST_SHARE,
        "stamp": stamp,
        "listed": {get_note_key(os.path.realpath(note)) for note in listed},
        "markers": UNREAD,
        "verdicts": {},
        "locked": False,
        "removed": 0,
        "kept": {},
    }
    seen.update(removed=0, kept=run["kept"])
    try:
        folders = find_old_notes(get_turned(keys), run)
        run.update(locked=True, until=until)
        for folder, found in folders.items():
            clean_folder(folder, found, run)
    finally:
        seen["removed"] = run["removed"]


def get_turned(keys):
    first = os.getpid() % len(keys)

    return keys[first:] + keys[:first]


def set_kept(
    run,
    reason,
    count=1,
):
    run["kept"][reason] = run["kept"].get(reason, 0) + count


def is_late(run):
    return time.monotonic() >= run["until"]


def find_old_notes(keys, run):
    folders = {}
    for index, key in enumerate(keys):
        if is_late(run):
            set_kept(run, "late", len(keys) - index)
            break
        reason, record, _ = get_checked_note(key, run)
        if reason not in (None, "gone"):
            set_kept(run, reason)
            continue
        folders.setdefault(os.path.dirname(record["note"]), []).append(key)

    return folders


def clean_folder(
    folder,
    keys,
    run,
):
    if is_late(run) or run["removed"] >= CLEAN_LIMIT:
        set_kept(run, "late" if is_late(run) else "limit", len(keys))
        return
    lock, _ = get_index_lock(folder, 0)
    if lock is None:
        set_kept(run, "busy", len(keys))
        return
    try:
        taken, _ = get_taken_lock(True, None)
        if taken is None:
            set_kept(run, "busy", len(keys))
            return
        try:
            clean_locked(keys, run)
        finally:
            os.close(taken)
    finally:
        os.close(lock)


def clean_locked(keys, run):
    run["markers"] = UNREAD
    for index, key in enumerate(keys):
        if is_late(run) or run["removed"] >= CLEAN_LIMIT:
            set_kept(run, "late" if is_late(run) else "limit", len(keys) - index)
            return
        reason, record, identity = get_checked_note(key, run)
        reason = reason or remove_note(record["note"], identity, run)
        if reason == "gone":
            remove_created_record(key)
            continue
        if reason == "changed":
            set_kept(run, reason, len(keys) - index)
            return
        if reason:
            set_kept(run, reason)
            continue
        remove_created_record(key)
        run["removed"] += 1


def remove_note(
    note,
    identity,
    run,
):
    folder, before = os.path.dirname(note), None
    reason = find_change(note, identity, run["stamp"])
    if reason:
        return reason
    if in_memory(note):
        before, error = remove_index_entry(folder, os.path.basename(note))
        if error:
            return "index"
    test_pause()
    reason = (
        get_memory_reason(note)
        or ("late" if is_late(run) else None)
        or ("term-changed" if find_keep_days() != run["days"] else None)
        or find_change(note, identity, run["stamp"])
        or unlink_note(note)
    )
    if reason not in (None, "gone") and before is not None:
        return restore_index(folder, before) or reason

    return reason


def find_change(
    note,
    identity,
    stamp,
):
    try:
        used = get_saves_stamp() != stamp
    except OSError:
        used = True
    try:
        same = get_identity(os.lstat(note)) == identity
    except FileNotFoundError:
        return "gone"
    except OSError:
        return "not-removed"

    return None if same and not used else "changed"


def unlink_note(note):
    try:
        os.unlink(note)
    except FileNotFoundError:
        return "gone"
    except OSError:
        return "not-removed"

    return None


def get_saves_stamp():
    try:
        return os.lstat(get_saves_path()).st_mtime_ns
    except FileNotFoundError:
        return None


def get_identity(info):
    return (
        info.st_dev,
        info.st_ino,
        info.st_size,
        info.st_mtime_ns,
        info.st_ctime_ns,
    )


def get_checked_note(key, run):
    if key in run["listed"]:
        return "listed", None, None
    state, record = get_created_record(key)
    if state != "ok":
        return "bad-record", None, None
    note = record["note"]
    if not is_created_place(note):
        return "place", record, None
    try:
        info = os.lstat(note)
    except FileNotFoundError:
        return "gone" if os.path.isdir(os.path.dirname(note)) else "no-folder", record, None
    except OSError:
        return "unreadable", record, None
    reason = (
        get_record_reason(record, run)
        or get_file_reason(info, run)
        or get_marker_reason(note, info, run)
        or get_reader_reason(note, run)
        or get_memory_reason(note)
        or get_content_reason(note, info, record["sha256"])
    )

    return reason, record, get_identity(info)


def get_age_reason(when, run):
    if when > run["now"]:
        return "clock"

    return None if run["now"] - when > run["age"] else "fresh"


def get_stamp_reason(value, run):
    try:
        when = datetime.strptime(value, STAMP).replace(tzinfo=timezone.utc)
    except (TypeError, ValueError):
        return "clock"

    return get_age_reason(when, run)


def get_record_reason(record, run):
    if record["saved_at"] is None:
        return "not-saved"

    return get_stamp_reason(record["saved_at"], run) or get_stamp_reason(record["created_at"], run)


def get_file_reason(info, run):
    if not stat.S_ISREG(info.st_mode):
        return "not-file"
    if info.st_uid != os.getuid():
        return "owner"
    if info.st_nlink != 1:
        return "links"
    try:
        when = datetime.fromtimestamp(info.st_mtime, timezone.utc)
    except (OSError, OverflowError, ValueError):
        return "clock"

    return get_age_reason(when, run)


def find_markers(run):
    try:
        names = os.listdir(state_dir())
    except OSError:
        return None
    markers = []
    for name in names:
        if is_late(run):
            return None
        if not name.endswith(".json"):
            continue
        state, marker = get_small_json(os.path.join(state_dir(), name), MARKER_LIMIT)
        if state == "absent":
            continue
        if state != "ok" or not is_marker_shape(marker):
            return None
        markers.append(marker)

    return markers


def is_marker_of(
    marker,
    note,
    info,
):
    path = os.path.expanduser(marker["note"])
    if path == note:
        return True
    try:
        return os.path.samestat(os.stat(path), info)
    except (FileNotFoundError, NotADirectoryError):
        return False
    except (OSError, ValueError):
        return True


def get_marker_reason(
    note,
    info,
    run,
):
    if run["markers"] is UNREAD:
        run["markers"] = find_markers(run)
    if run["markers"] is None:
        return "late" if is_late(run) else "markers-unreadable"
    for marker in run["markers"]:
        if not is_marker_of(marker, note, info):
            continue
        reason = get_stamp_reason(marker["saved_at"], run) or get_process_reason(marker, run)
        if reason:
            return reason

    return None


def get_process_reason(entry, run):
    key = entry["pid"], entry["started"]
    if key not in run["verdicts"]:
        if run["locked"]:
            return "unknown-process"
        run["verdicts"][key] = get_verdict(get_pid_state(entry["pid"], run["until"]), entry)
    verdict = run["verdicts"][key]
    if verdict == "dead":
        return None

    return "in-use" if verdict == "alive" else "unknown-process"


def get_reader_reason(note, run):
    kind = get_taken_kind()
    if kind == "absent":
        return None
    key = get_note_key(note)
    state, data = get_small_json(get_mark_path(key), TAKEN_LIMIT) if kind == "folder" else ("unreadable", None)
    if state == "absent":
        return None
    if state != "ok" or not is_mark_shape(data, key) or len(data["readers"]) > READER_LIMIT:
        return "readers-unreadable"
    if not all(is_reader(entry) for entry in data["readers"]):
        return "readers-unreadable"
    for reader in data["readers"]:
        reason = get_process_reason(reader, run)
        if reason:
            return reason

    return None


def get_memory_reason(note):
    path = os.path.join(os.path.dirname(note), MEMORY_NAME)
    try:
        os.lstat(path)
    except FileNotFoundError:
        return None
    except OSError:
        return "memory-unreadable"
    text, error = get_small_text(path, MEMORY_SIZE_LIMIT)
    if error:
        return "memory-unreadable"

    name = re.escape(os.path.basename(note)[:-len(".md")].casefold())

    return "in-memory" if re.search(rf"(?<![\w-]){name}(?![\w-])", text.casefold()) else None


def get_content_reason(
    note,
    info,
    sha,
):
    try:
        fd = os.open(note, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        return "unreadable"
    try:
        same = get_identity(os.fstat(fd)) == get_identity(info)
        data, error = get_regular_bytes(fd, SOURCE_SIZE_LIMIT)
    except OSError:
        return "unreadable"
    finally:
        os.close(fd)
    if error:
        return "unreadable"

    return None if same and hashlib.sha256(data).hexdigest() == sha else "edited"
