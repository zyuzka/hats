"""Whether the note of this Claude process may go back after /clear, and the record of the session /clear ended.

Part of handoff.py, which holds the contract of the whole hook."""
import json
import os
import sys
import time
from datetime import datetime, timezone

import handoff_state
from handoff_clock import get_now, time_budget
from handoff_consts import (
    ENDED_AGE,
    ENDED_BUDGET_S,
    ENDED_LIMIT,
    FUTURE_SPARE,
    REFUSED_EXPIRED,
    REFUSED_OTHER_SESSION,
    REFUSED_UNDATED,
    SESSION_ID,
    STAMP,
    USER_LINE_START,
)
from handoff_files import get_small_json
from handoff_markers import get_ended_file, get_shown_age, marker_file, saved_time, session_id
from handoff_paths import state_dir
from handoff_proc import claude_process
from handoff_runlog import write_trace
from handoff_text import clip, get_shown, get_topic
from hats_common import write_text_whole


def get_refusal(
    marker,
    session,
    seen,
):
    """The outcome that keeps the note back, or None; a check that fails gives the note as before and says so."""
    try:
        return find_refusal(
            marker,
            session,
            seen,
        )
    except Exception as error:
        seen.update(fresh="error", fresh_error=type(error).__name__)
        return None


def find_refusal(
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
    ended, reason = find_ended(
        marker,
        saved,
        now,
    )
    if ended is None or ended == session:
        seen["ended"] = reason or "new-session"
        return None
    seen["ended"] = "same" if ended == saver else "other"

    return None if ended == saver else "other-session"


def find_ended(
    marker,
    saved,
    now,
):
    """The session that this /clear ended, or None and why it is not known.

    A record older than the save, or than ENDED_AGE, is of an earlier /clear: SessionEnd of this one did not run
    or was cut short."""
    state, data = get_small_json(get_ended_file(marker["_path"]), ENDED_LIMIT)
    if state == "absent":
        return None, "no-record"
    if state != "ok" or not isinstance(data, dict):
        return None, "bad-record"
    session, at = data.get("session"), get_time(data.get("at"))
    if not isinstance(session, str) or not SESSION_ID.fullmatch(session) or at is None:
        return None, "bad-record"
    if at < saved or now - at > ENDED_AGE or at - now > ENDED_AGE:
        return None, "old-record"

    return session, None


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
    if not os.path.isfile(marker_path):
        return
    write_text_whole(
        state_dir(),
        os.path.basename(get_ended_file(marker_path)),
        json.dumps({"session": session_id(data), "at": get_now().strftime(STAMP)}),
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
