"""Whether the note of this Claude process may go back after /clear, and the record of the session /clear ended.

Part of handoff.py, which holds the contract of the whole hook."""
import json
import os
import re
import sys
import time
from datetime import datetime, timezone

import handoff_state
from handoff_clock import get_now, time_budget
from handoff_consts import (
    ENDED_AGE,
    ENDED_BEFORE_LIMIT,
    ENDED_BUDGET_S,
    ENDED_LIMIT,
    FUTURE_SPARE,
    OWN_STAGE_END,
    OWN_STAGES_FOLDER,
    REFUSED_CLEARED_AGAIN,
    REFUSED_EXPIRED,
    REFUSED_OTHER_SESSION,
    REFUSED_UNDATED,
    SESSION_ID,
    STAGE_LIMIT,
    STAGES_FOLDER,
    STAMP,
    USER_LINE_START,
)
from handoff_files import get_small_json, remove_quietly, usable
from handoff_markers import get_ended_file, get_shown_age, load_markers, marker_file, saved_time, session_id
from handoff_paths import allowed_note, state_dir
from handoff_proc import claude_process
from handoff_requests import (
    get_command,
    get_journal_entry,
    get_lines_from_end,
    get_open_journal,
    get_parts,
    get_sent_time,
    get_until,
)
from handoff_runlog import write_trace
from handoff_text import clip, get_shown, get_topic
from hats_common import get_state_root, write_text_whole

SAVE_CALL = re.compile(r"/handoff\.py\"?\s+save\s")


def get_refusal(
    data,
    marker,
    session,
    seen,
):
    """The outcome that keeps the note back, or None; a check that fails gives the note as before and says so."""
    try:
        return find_refusal(
            data,
            marker,
            session,
            seen,
        )
    except Exception as error:
        seen.update(fresh="error", fresh_error=type(error).__name__)
        return None


def find_refusal(
    data,
    marker,
    session,
    seen,
):
    now = get_now()
    saved = saved_time(marker)
    if saved is None or saved - now > FUTURE_SPARE:
        return "note-undated"
    if now - saved > get_shown_age():
        return "note-expired"
    saver = marker.get("session")
    if saver is None:
        seen["ended"] = "no-session"
        return None
    ended, reason, before = find_ended(
        marker,
        saved,
        now,
    )
    if ended is None or ended == session:
        seen["ended"] = reason or "new-session"
        return None
    if ended == saver:
        seen["ended"] = "same"
        return None
    if is_branch(
        data,
        marker,
        ended,
        saved,
    ):
        seen["ended"] = "branch"
        marker["_branch"] = ended
        return None
    seen["ended"] = "other"

    return "cleared-again" if saver in before else "other-session"


def is_branch(
    data,
    marker,
    ended,
    saved,
):
    """Whether the session that ended is a copy (/branch) of the one that saved the note, made after the save.

    /branch copies the conversation into the journal of a new session, so the call of the save and its output stand
    there; any other session of the process has no such call with an output later than saved_at, or its own save would
    be the marker. The output alone is not enough: a session can read it from a file."""
    given = data.get("transcript_path")
    if not usable(given) or not os.path.isabs(given):
        return False
    fd, size = get_open_journal(os.path.join(os.path.dirname(given), ended + ".jsonl"))
    if fd is None:
        return False
    try:
        return has_save(
            get_lines_from_end(
                fd,
                size,
                get_until(),
            ),
            marker,
            saved,
        )
    except TimeoutError:
        return False
    finally:
        os.close(fd)


def has_save(
    lines,
    marker,
    saved,
):
    """Whether the lines, newest first, hold the output of this save and, before it, the call that made it."""
    name = os.path.basename(marker["_path"]).encode("utf-8")
    calls = set()
    for line in lines:
        if name in line:
            calls |= get_save_output_calls(
                line,
                marker,
                saved,
            )
        if calls and b"tool_use" in line and is_save_call(line, calls):
            return True

    return False


def get_save_output_calls(
    line,
    marker,
    saved,
):
    entry = get_journal_entry(line)
    result = entry.get("toolUseResult") if entry else None
    stdout = result.get("stdout") if isinstance(result, dict) else None
    sent = get_sent_time(entry) if entry else None
    if entry is None or entry.get("type") != "user" or not isinstance(stdout, str) or sent is None:
        return set()
    if sent < saved or f"marker: {marker['_path']}" not in stdout.split("\n"):
        return set()

    return {part["tool_use_id"] for part in get_parts(entry, "tool_result") if isinstance(part.get("tool_use_id"), str)}


def is_save_call(line, calls):
    entry = get_journal_entry(line)
    if entry is None or entry.get("type") != "assistant":
        return False

    return any(
        part.get("id") in calls and isinstance(part.get("input"), dict) and SAVE_CALL.search(get_command(part["input"]))
        for part in get_parts(entry, "tool_use")
    )


def set_branch(data, marker, session):
    """Names the branch once more for a note given again to the same session, so its journal is read as the first time."""
    try:
        find_refusal(
            data,
            marker,
            session,
            {},
        )
    except Exception:
        return


def is_cleared_by_mod(marker):
    """Whether the mod itself cleared the session right after this save: it lets no message in between them, and its
    stage file says "cleared" before /clear runs."""
    root, session, saved = get_state_root(), marker.get("session"), saved_time(marker)
    if root is None or session is None or saved is None:
        return False
    files = [
        os.path.join(root, OWN_STAGES_FOLDER, session + OWN_STAGE_END),
        os.path.join(root, STAGES_FOLDER, session + ".json"),
    ]

    return any(is_cleared_stage(
        path,
        marker,
        saved,
    ) for path in files)


def is_cleared_stage(
    path,
    marker,
    saved,
):
    state, data = get_small_json(path, STAGE_LIMIT)
    if state != "ok" or not isinstance(data, dict) or data.get("stage") != "cleared":
        return False
    at, named = get_time(data.get("at")), data.get("marker")
    is_this = isinstance(named, str) and os.path.basename(named) == os.path.basename(marker["_path"])

    return is_this and at is not None and at >= saved and abs(get_now() - at) <= ENDED_AGE


def find_ended(
    marker,
    saved,
    now,
):
    """The session that this /clear ended, or None and why it is not known, and the sessions that a /clear ended just
    before it, after the save.

    A record older than the save, or than ENDED_AGE, is of an earlier /clear: SessionEnd of this one did not run
    or was cut short."""
    state, data = get_small_json(get_ended_file(marker["_path"]), ENDED_LIMIT)
    if state == "absent":
        return None, "no-record", ()
    found = get_end(data) if state == "ok" else None
    if found is None:
        return None, "bad-record", ()
    session, at = found
    if at < saved or abs(now - at) > ENDED_AGE:
        return None, "old-record", ()
    before = [get_end(item) for item in get_before(data)]

    return session, None, {end[0] for end in before if end is not None and end[1] >= saved}


def find_ended_save(proc):
    """The newest save on disk of the session this /clear ended, made in another Claude process (claude --resume), or None.

    Only the person is told of it, and nothing is handed over. A process with a marker of its own, readable or not, goes
    by that one. The record is of this /clear alone, so it is removed once read."""
    own_path = os.path.join(state_dir(), marker_file(*proc))
    if os.path.lexists(own_path):
        return None
    path = get_ended_file(own_path)
    state, data = get_small_json(path, ENDED_LIMIT)
    end = get_end(data) if state == "ok" else None
    if state != "absent":
        remove_quietly(path)
    if end is None or abs(get_now() - end[1]) > ENDED_AGE:
        return None
    saves = find_saves(end[0])
    if not saves:
        return None
    marker = max(saves, key=saved_time)
    note = allowed_note(marker["note"], marker["cwd"])

    return None if note is None else dict(marker, note=note)


def find_saves(session):
    return [marker for marker in load_markers() if marker.get("session") == session and saved_time(marker) is not None]


def get_end(item):
    """The session and the time of one record, or None when it is not one."""
    if not isinstance(item, dict):
        return None
    session, at = item.get("session"), get_time(item.get("at"))
    if not isinstance(session, str) or not SESSION_ID.fullmatch(session) or at is None:
        return None

    return session, at


def get_before(data):
    before = data.get("before")

    return before if isinstance(before, list) else []


def get_earlier_ends(path, now):
    """The ends that lead to this one, newest first: each /clear at most ENDED_AGE after the one before it."""
    state, data = get_small_json(path, ENDED_LIMIT)
    found = get_end(data) if state == "ok" else None
    if found is None or abs(now - found[1]) > ENDED_AGE:
        return []

    return [
        {
            "session": found[0],
            "at": data["at"],
        },
        *get_before(data),
    ][:ENDED_BEFORE_LIMIT]


def get_time(value):
    try:
        return datetime.strptime(value, STAMP).replace(tzinfo=timezone.utc)
    except (TypeError, ValueError):
        return None


def get_refused_line(marker, refusal):
    reason = {
        "note-expired": REFUSED_EXPIRED.format(get_shown_age().days, get_shown(marker["saved_at"])),
        "note-undated": REFUSED_UNDATED,
        "other-session": REFUSED_OTHER_SESSION,
        "cleared-again": REFUSED_CLEARED_AGAIN,
    }[refusal]

    return f"{USER_LINE_START} anchor \"{get_topic(marker)}\" not given — {reason}: {get_shown(marker['note'])}"


def run_ended():
    """The SessionEnd hook of /clear: prints nothing, exits 0, and one line of runs.log says what it did."""
    began = time.monotonic()
    seen = {"command": "ended"}
    try:
        record_ended(seen)
    except Exception as error:
        seen.update(outcome="error", error=type(error).__name__, message=clip(str(error)))
    if "outcome" in seen:
        write_trace(seen, began)

    return 0


def record_ended(seen):
    if os.environ.get("HANDOFF_OFF") == "1":
        return
    data = find_input()
    if data is None or data.get("hook_event_name") != "SessionEnd" or session_id(data) is None:
        seen["outcome"] = "bad-input"
        return
    if data.get("reason") != "clear" or not is_any_marker():
        return
    handoff_state.deadline = time.monotonic() + time_budget(ENDED_BUDGET_S)
    seen["session"] = session_id(data)
    proc = claude_process()
    if not proc:
        seen["outcome"] = "no-process"
        return
    marker_path = os.path.join(state_dir(), marker_file(*proc))
    path, now = get_ended_file(marker_path), get_now()
    if not os.path.isfile(marker_path) and not os.path.lexists(path) and not find_saves(session_id(data)):
        return
    write_text_whole(
        state_dir(),
        os.path.basename(path),
        json.dumps({
            "session": session_id(data),
            "at": now.strftime(STAMP),
            "before": get_earlier_ends(path, now),
        }),
    )
    seen.update(outcome="recorded", pid=proc[0])


def find_input():
    try:
        data = json.loads(sys.stdin.read() or "{}")
    except (ValueError, RecursionError):
        return None

    return data if isinstance(data, dict) else None


def is_any_marker():
    try:
        return any(name.endswith(".json") for name in os.listdir(state_dir()))
    except OSError:
        return False
