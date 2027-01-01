"""The start hook: the note after /clear or the list of closed sessions.

Part of handoff.py, which holds the contract of the whole hook."""
import json
import os
import sys
import time
from datetime import datetime, timezone

import handoff_state
from handoff_clock import out_of_time, test_pause, time_budget
from handoff_consts import (
    CHECK_SPARE_S,
    LIST_LIMIT,
    LOCK_SPARE_S,
    SOURCE_SIZE_LIMIT,
    UNREADABLE_NOTE,
    USER_LINE_START,
)
from handoff_clean import clean_notes
from handoff_facts import find_marked_list, get_clear_output, get_reader_states
from handoff_files import read_note, remove_quietly, same_path, usable
from handoff_events import set_event_of_start, set_given
from handoff_fresh import find_continued, get_refusal, get_refused_line, set_branch
from handoff_markers import (
    checked_markers,
    get_shown_age,
    handed_file,
    handed_session,
    load_markers,
    record_handed,
    saved_time,
    session_id,
)
from handoff_marks import find_group_reals, get_others
from handoff_output import say, say_within
from handoff_proc import claude_process, liveness
from handoff_render import get_list_blocks, get_receiver, get_saved_at, get_unlisted_line, render_own
from handoff_taken import (
    find_plan,
    find_plan_temps,
    find_snapshot,
    get_snapshot_mark,
    get_taken_lock,
    remove_dead_reads,
    remove_temps,
    set_replaced_all,
    set_unlisted,
)
from handoff_text import clip, get_model_topic, get_shown, get_topic
from handoff_walk import find_journal_facts
from hats_common import unattended

SAME_PROCESS = "by this same Claude process"
OTHER_PROCESS = "in another Claude process"


def cmd_start(seen):
    if os.environ.get("HANDOFF_OFF") == "1":
        seen["outcome"] = "off"
        return 0
    try:
        data = json.loads(sys.stdin.read() or "{}")
    except (ValueError, RecursionError):
        seen["outcome"] = "bad-input"
        return 0
    if not isinstance(data, dict):
        seen["outcome"] = "bad-input"
        return 0
    source, cwd = data.get("source"), data.get("cwd")
    session = session_id(data)
    seen.update(source=clip(source), session=session, cwd=clip(cwd) if usable(cwd) else None)
    if source not in ("clear", "startup") or not usable(cwd):
        seen["outcome"] = "skipped"
        return 0
    if source == "startup" and unattended():
        seen["outcome"] = "unattended"
        return 0
    handoff_state.tell = not unattended()
    handoff_state.deadline = time.monotonic() + time_budget()
    markers = checked_markers()
    if source == "clear":
        proc = claude_process()
        if not proc:
            seen["outcome"] = "no-process"
            say(f"{USER_LINE_START} could not identify this Claude process, no anchor given", None)
            return 0
        seen["pid"] = proc[0]
        own = [m for m in markers if m["pid"] == proc[0] and m["started"] == proc[1]]
        continued, held = (None, None) if own else find_continued(
            data,
            proc,
            session,
            seen,
        )
        if continued is not None:
            own = [dict(m, _continued=True) for m in markers if m["_path"] == continued["_path"]]
        if own:
            set_event_of_start(own[0], seen)
        given = handed_session(own[0]) if own and session else None
        refusal = None
        if own and given is None:
            refusal = held if continued is not None else get_refusal(data, own[0], session, seen)
        if continued is None and given is not None and given == session:
            set_branch(data, own[0], session)
        if handoff_state.tell:
            set_unlisted(
                proc,
                find_kept_reals(
                    [] if refusal else own,
                    given,
                    session,
                    markers,
                ),
                seen,
            )
        if not own:
            gone = find_gone_marker(proc, continued)
            if gone is not None:
                set_event_of_start(gone, seen)
                seen["outcome"] = "note-gone"
                say(f"{USER_LINE_START} anchor \"{get_topic(gone)}\" not given — its note is gone: {get_shown(gone['note'])}", None)
                return 0
            if continued is not None:
                set_event_of_start(continued, seen)
                seen["outcome"] = "note-not-allowed"
                say(get_refused_line(continued, "note-not-allowed"), None)
                return 0
            seen["outcome"] = "no-own-marker"
            say(f"{USER_LINE_START} no anchor saved in this Claude process", None)
            return 0
        if given is not None and given != session:
            say_handed_elsewhere(own[0], given, seen)
            return 0
        if refusal:
            seen["outcome"] = refusal
            say(get_refused_line(own[0], refusal), None)
            return 0
        text, sha = read_note(own[0]["note"], SOURCE_SIZE_LIMIT)
        if text is None:
            seen["outcome"] = "note-unreadable"
            say(
                f"{USER_LINE_START} {UNREADABLE_NOTE} of anchor \"{get_topic(own[0])}\", not given — "
                f"{get_shown(own[0]['note'])}",
                None,
            )
            return 0
        own[0]["_requests"], own[0]["_after"] = find_journal_facts(
            data,
            own[0],
            session,
            seen,
        )
        own[0]["_edited"] = is_edited(own[0], sha)
        if own[0]["_edited"]:
            seen["edited"] = True
        is_claimed = continued is not None and given is None
        if is_claimed and not claim_note(
            own[0],
            proc,
            session,
            seen,
        ):
            return 0
        if not handoff_state.tell:
            say(*get_clear_output(own[0], get_body(own[0], text), None))
        elif not set_given_note(
            own[0],
            text,
            proc,
            markers,
            session,
            seen,
        ):
            seen["outcome"] = "not-printed"
            if is_claimed:
                remove_quietly(handed_file(own[0]))
            return 0
        if session and given is None and not is_claimed:
            record_handed(own[0], session)
        receiver = "none" if not session else ("new" if given is None else "same")
        seen.update(outcome="gave-note", receiver=receiver)
        set_given(
            own[0],
            sha,
            seen,
        )
        return 0
    user, model, listed = find_closed_list(cwd, markers, seen)
    say(user, model)
    clean_notes(seen, listed)
    return 0


def say_handed_elsewhere(marker, given, seen):
    seen.update(outcome="handed-elsewhere", handed_to=clip(given))
    say(f"{USER_LINE_START} anchor \"{get_topic(marker)}\" was already given to {get_receiver(given)}", None)


def claim_note(
    marker,
    proc,
    session,
    seen,
):
    """Records the hand-over of a note of another process before it is printed, and says whether this session has it.

    Several processes can go on with the session that saved and clear it at once, so the record is read again and
    written under the lock; a note that cannot be recorded could be given twice and is not given."""
    lock, _ = get_taken_lock(True, handoff_state.deadline - LOCK_SPARE_S)
    given = None
    if lock is not None:
        try:
            if handed_session(marker) is None:
                record_handed(marker, session)
            given = handed_session(marker)
        finally:
            os.close(lock)
    if given == session:
        return True
    if handoff_state.tell:
        set_unlisted(proc, [], seen)
    if given is not None:
        say_handed_elsewhere(marker, given, seen)
        return False
    seen["outcome"] = "hand-over-unrecorded"
    say(get_refused_line(marker, "hand-over-unrecorded"), None)

    return False


def cmd_list(cwd):
    if os.environ.get("HANDOFF_OFF") == "1":
        return 0
    handoff_state.tell = True
    handoff_state.deadline = time.monotonic() + time_budget()
    user, model, _ = find_closed_list(cwd, checked_markers(), {})
    say(user, model)
    return 0


def find_closed_list(cwd, markers, seen):
    now = datetime.now(timezone.utc)
    shown_age = get_shown_age()
    closed = []
    unchecked = 0
    for marker in markers:
        late = out_of_time()
        here = marker["cwd"] == cwd if late else same_path(marker["cwd"], cwd)
        if not here:
            continue
        when = saved_time(marker)
        if when is None or now - when > shown_age:
            continue
        state = "unknown" if late else liveness(marker)
        if state == "unknown":
            unchecked += 1
        if state != "closed":
            continue
        closed.append((when, marker))
    seen["unchecked"] = unchecked
    if not closed:
        seen["outcome"] = "unchecked" if unchecked else "no-closed"
        return get_unlisted_line(unchecked), None, []
    closed.sort(key=lambda pair: pair[0], reverse=True)
    shown = [marker for _, marker in closed[:LIST_LIMIT]]
    blocks = get_list_blocks(shown)
    user, model = find_marked_list(
        shown,
        len(closed) - len(shown),
        unchecked,
        blocks,
        markers,
        seen,
    )
    seen.update(outcome="listed", listed=len(shown))

    return user, model, [marker["note"] for marker in shown]


def is_edited(marker, sha):
    saved = marker.get("sha256")

    return isinstance(saved, str) and saved != sha


def get_body(marker, text):
    """The text of render_own; for a note saved in another process its first line says so, in no more characters."""
    body = render_own(marker, text)
    if not marker.get("_continued"):
        return body
    saved, topic = get_saved_at(marker), get_model_topic(marker)
    first, line_break, rest = body.partition("\n")
    end = first.index(topic) + len(topic)
    fixed = first[end:].replace(f"{saved} {SAME_PROCESS}", f"{saved} {OTHER_PROCESS}", 1)

    return first[:end] + fixed + line_break + rest


def find_gone_marker(proc, continued):
    if continued is not None:
        return continued if is_path_gone(continued["note"]) else None
    for marker in load_markers():
        if marker["pid"] == proc[0] and marker["started"] == proc[1] and is_path_gone(marker["note"]):
            return marker

    return None


def is_path_gone(path):
    try:
        os.lstat(path)
    except (FileNotFoundError, NotADirectoryError):
        return True
    except (OSError, ValueError):
        return False

    return False


def is_handed_elsewhere(given, session):
    return given is not None and given != session


def find_kept_reals(
    own,
    given,
    session,
    markers,
):
    if not own or is_handed_elsewhere(given, session):
        return []

    return find_group_reals(own[0]["note"], markers)


def find_checked_snapshot(given, seen):
    try:
        snapshot = find_snapshot(given["reals"], given["proc"])
        others = get_others(snapshot["union"], given["proc"])
        given.update(snapshot=snapshot, states=get_reader_states(others, handoff_state.deadline, {}))
        return True
    except Exception as error:
        seen.update(reader="error", marks_error=type(error).__name__)
        return False


def set_given_locked(given, seen):
    plan = find_plan(
        given["reals"],
        given["proc"],
        given["session"],
        given["snapshot"]["union"],
        given["states"],
    )
    mark = plan["mark"] if plan else dict(get_snapshot_mark(given["snapshot"], given["states"], given["proc"]), unreadable=True)
    pairs, reason = find_plan_temps(plan, given["proc"])
    user, model = get_clear_output(given["marker"], given["body"], mark)
    if not say_within(user, model, "SessionStart"):
        remove_temps(pairs)
        seen["reader"] = "not-printed"
        return False
    if reason:
        seen.update(reader="not-recorded", reason=reason)
        return True
    test_pause()
    reason = set_replaced_all(pairs)
    if reason:
        seen.update(reader="not-recorded", reason=reason)
        return True
    remove_dead_reads(plan["dead"])
    seen["reader"] = "again" if plan["again"] else "took"

    return True


def set_given_note(
    marker,
    text,
    proc,
    markers,
    session,
    seen,
):
    deadline = handoff_state.deadline
    given = {
        "marker": marker,
        "reals": find_group_reals(marker["note"], markers),
        "proc": proc,
        "session": session,
    }
    handoff_state.deadline = deadline - CHECK_SPARE_S
    try:
        checked_ok = find_checked_snapshot(given, seen)
        given["body"] = get_body(marker, text)
    finally:
        handoff_state.deadline = deadline
    if not checked_ok:
        say(*get_clear_output(marker, given["body"], None))
        return True
    lock, reason = get_taken_lock(True, handoff_state.deadline - LOCK_SPARE_S)
    if lock is None:
        say(*get_clear_output(marker, given["body"], get_snapshot_mark(given["snapshot"], given["states"], proc)))
        seen.update(reader="not-recorded", reason=reason)
        return True
    try:
        return set_given_locked(given, seen)
    finally:
        os.close(lock)
