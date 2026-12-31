"""The fields of the contract hats-handoff-events, version 1, in runs.log: one save joined with its hand-overs.

Part of handoff.py, which holds the contract of the whole hook; docs/handoff-events.md is the contract for a reader."""
import hashlib

import handoff_state
from handoff_consts import (
    CUT_LINE,
    EVENTS_VERSION,
    NOTE_END,
    NOTE_OPEN,
    NOW_HEADING,
    QUOTE,
    SECRET_CUT_LINE,
    SESSION_ID,
)
from handoff_markers import handed_key
from handoff_runlog import write_trace
from handoff_text import get_units


def get_checkpoint_id(marker):
    """Names one save: the same in the line of the save and in the lines of its hand-overs."""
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
            now_heading=any(NOW_HEADING.match(line) for line in text.split("\n")),
        )
        if marker.get("session"):
            seen["session"] = marker["session"]
    except Exception:
        return
    write_trace(seen, began)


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
    text,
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
        cut=is_cut(model, text),
    )


def is_cut(model, text):
    lines = model.split("\n")
    if NOTE_END not in lines:
        return True
    last = lines[len(lines) - 2 - lines[::-1].index(NOTE_END)]

    if last == NOTE_OPEN:
        return bool(text.strip())

    return last in (QUOTE + CUT_LINE, QUOTE + SECRET_CUT_LINE)
