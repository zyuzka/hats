"""The fields of the contract hats-handoff-events, version 1, in runs.log: one save joined with its hand-overs.

Part of handoff.py, which holds the contract of the whole hook; docs/handoff-events.md is the contract for a reader."""
import hashlib
import re
import secrets

import handoff_state
from handoff_consts import EVENTS_VERSION, NOW_HEADING, SESSION_ID
from handoff_markers import handed_key
from handoff_runlog import write_trace
from handoff_text import body_start, get_units

CHECKPOINT_ID = re.compile(r"[0-9a-f]{16}")


def create_checkpoint_id():
    return secrets.token_hex(8)


def get_checkpoint_id(marker):
    """Names one save: the same in the line of the save and in the lines of its hand-overs. A marker of an earlier version
    has no id of its own and gets one from its time and note."""
    own = marker.get("checkpoint")
    if isinstance(own, str) and CHECKPOINT_ID.fullmatch(own):
        return own

    return hashlib.sha256(handed_key(marker).encode("utf-8", errors="surrogatepass")).hexdigest()[:16]


def get_event(command, marker):
    return {
        "v": EVENTS_VERSION,
        "command": command,
        "checkpoint_id": get_checkpoint_id(marker),
    }


def write_saved(
    marker,
    text,
    began,
):
    """One line for a save that wrote its marker; without a session id in the marker the line has none."""
    try:
        seen = get_event("save", marker)
        seen.update(
            outcome="saved",
            pid=marker["pid"],
            note_sha256=marker["sha256"],
            note_units=get_units(text),
            now_heading=has_now_heading(text),
        )
        if marker.get("session"):
            seen["session"] = marker["session"]
    except Exception:
        return
    write_trace(seen, began)


def has_now_heading(text):
    lines = text.split("\n")

    return any(NOW_HEADING.match(line) for line in lines[body_start(lines):])


def set_event_of_start(marker, seen):
    """Joins the line of `start` with the save of this process's own marker, whatever the outcome is."""
    try:
        seen.update(get_event("start", marker))
        session = marker.get("session")
        if isinstance(session, str) and SESSION_ID.fullmatch(session):
            seen["from_session"] = session
    except Exception:
        return


def set_given(
    marker,
    sha,
    seen,
):
    """What reached the model: the note as it was read, the length of the whole text and whether the note was cut."""
    model = handoff_state.given_text
    if model is None:
        return
    seen.update(
        note_sha256=sha,
        given_units=get_units(model),
        cut=marker["_cut"],
    )
    if marker.get("_branch"):
        seen["branch_session"] = marker["_branch"]
