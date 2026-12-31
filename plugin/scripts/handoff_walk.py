"""One pass over the journal of the session that saved the note: the user's last messages and the work after the save.

Part of handoff.py, which holds the contract of the whole hook."""
import os
import re
import time

from handoff_consts import (
    AFTER_SENT,
    AFTER_UNCHECKED,
    AFTER_WENT_ON,
    REQUESTS_WORK_SOURCES,
    USER_AFTER_SENT,
    USER_AFTER_UNCHECKED,
    WORK_TOOLS,
)
from handoff_fresh import is_cleared_by_mod
from handoff_markers import saved_time
from handoff_requests import (
    find_journal,
    get_block,
    get_chain,
    get_content,
    get_content_text,
    get_entry,
    get_lines_from_end,
    get_message_text,
    get_open_journal,
    get_sent_time,
    get_until,
    is_not_request,
    is_sent_by_user,
    set_walk_step,
)

COMMAND_START = "<command-message>"
ANCHOR_COMMAND = re.compile(r"<command-name>/?(?:hats:)?anchor</command-name>")
QUOTED = re.compile(r"\"[^\"]*\"|'[^']*'")
MORE_COMMANDS = re.compile(r"[;&\n`>]|\$\(")
OWN_SCRIPT = re.compile(r"sh \"[^\"]*/scripts/py\.sh\" \"[^\"]*/scripts/(?P<name>handoff|anchor-steps)\.py\"")
OWN_GIT = re.compile(r"git (?:-C \S+ )?(?:status -sb|log --oneline|stash list)(?:\s|$)")
AFTER_STEPS_LINE = "after anchor:"


def find_journal_facts(
    data,
    marker,
    session,
    seen,
):
    """The block of the user's last messages, or None, and what is known to have come after the save, or None.

    seen["requests"] and seen["after"] say what happened."""
    path, reason = find_journal(
        data,
        marker,
        session,
    )
    if path is None:
        seen.update(requests=reason, after=reason)
        return None, None
    pairs, after = get_walks(
        path,
        saved_time(marker),
        marker["note"],
        get_until(),
    )

    return get_requests(pairs, seen), get_after(
        after,
        marker,
        seen,
    )


def get_walks(
    path,
    saved,
    note,
    until,
):
    """Both walks after one reading of the journal; each has its "end": "done" or "reached" when it is whole."""
    pairs = {
        "done": False,
        "end": None,
        "pairs": [],
        "until": until,
        "waiting": None,
    }
    after = {
        "after_steps": set(),
        "calls_later": False,
        "calls_now": False,
        "count": 0,
        "end": None,
        "ids": set(),
        "index": os.path.join(os.path.dirname(note), "MEMORY.md"),
        "note": note,
        "past": "reached",
        "saved": saved,
    }
    walks = (pairs, after)
    fd, size = get_open_journal(path)
    if fd is None:
        set_ended(walks, "no-journal")
        return walks
    chain = {
        "at": None,
        "end": None,
    }
    try:
        for entry in get_chain(get_lines_from_end(
            fd,
            size,
            until,
        ), chain):
            set_step(pairs, set_pairs_step, entry)
            set_step(after, set_after_step, entry)
            if pairs["end"] and after["end"]:
                break
    except TimeoutError:
        set_ended(walks, "late")
    except Exception as error:
        set_ended(walks, "error", type(error).__name__)
    finally:
        os.close(fd)
    if pairs["end"] is None:
        set_pairs_done(pairs)
    if after["end"] is None:
        after["end"] = after["past"] if chain["end"] == "start" else "not-reached"

    return walks


def set_ended(
    walks,
    end,
    error=None,
):
    for walk in walks:
        if walk["end"] is None:
            walk.update(end=end, error=error)


def set_step(
    walk,
    step,
    entry,
):
    if walk["end"] is not None:
        return
    try:
        step(walk, entry)
    except Exception as error:
        set_ended([walk], "error", type(error).__name__)


def set_pairs_step(walk, entry):
    set_walk_step(walk, get_entry(entry))
    if walk["done"]:
        set_pairs_done(walk)


def set_pairs_done(walk):
    walk["end"] = "late" if time.monotonic() >= walk["until"] else "done"


def get_requests(walk, seen):
    if walk["end"] != "done":
        seen["requests"] = walk["end"]
        if walk["end"] == "error":
            seen["requests_error"] = walk["error"]
        return None
    pairs = walk["pairs"][::-1]
    lines, shown = get_block(pairs, "Claude Code")
    if lines is None:
        seen["requests"] = "none"
        return None
    seen["requests"] = shown

    return {
        "lines": lines,
        "last": pairs[-1][1],
    }


def set_after_step(walk, entry):
    """One entry, newest first: the messages and the calls after the save, up to the save itself."""
    sent = get_sent_time(entry)
    if sent is not None and sent <= walk["saved"]:
        walk["end"] = walk["past"]
        return
    is_message = is_user_work(entry) and not walk["ids"] & get_ids(entry)
    has_calls = entry.get("type") == "assistant" and set_calls(walk, entry)
    if sent is None and (is_message or has_calls):
        walk["past"] = "no-time"
    elif is_message:
        walk["count"] += 1
    if has_calls:
        walk["calls_now"] = True
    walk["ids"] |= get_ids(entry)
    walk["after_steps"] |= get_after_steps_ids(entry)
    if is_turn_start(entry):
        walk["calls_later"] = walk["calls_later"] or walk["calls_now"]
        walk["calls_now"] = False


def is_user_work(entry):
    """A message or a command of the user that gives work; the anchor command and a built-in command do not."""
    queued = get_queued(entry)
    if queued is not None:
        return not is_not_request(get_content_text(queued.get("prompt")).strip())
    text = get_message_text(entry).strip()
    if text.startswith(COMMAND_START):
        return is_users_command(entry) and ANCHOR_COMMAND.search(text) is None

    return is_sent_by_user(entry, REQUESTS_WORK_SOURCES) and not is_not_request(text)


def get_queued(entry):
    """The attachment that holds a message the user sent in the middle of a turn, or None."""
    queued = entry.get("attachment")
    if entry.get("type") != "attachment" or not isinstance(queued, dict) or queued.get("type") != "queued_command":
        return None
    origin = queued.get("origin")
    is_human = isinstance(origin, dict) and origin.get("kind") == "human"

    return queued if is_human and queued.get("commandMode") == "prompt" and queued.get("isMeta") is not True else None


def is_users_command(entry):
    """A skill or a user's own command: Claude Code writes <command-message> first, and <command-name> first for a
    built-in one."""
    origin = entry.get("origin")
    is_human = origin is None or isinstance(origin, dict) and origin.get("kind") == "human"

    return entry.get("type") == "user" and is_human and entry.get("isMeta") is not True


def get_ids(entry):
    queued = get_queued(entry) or {}
    ids = (
        entry.get("uuid"),
        entry.get("deliveryId"),
        queued.get("source_uuid"),
        queued.get("delivery_id"),
    )

    return {value for value in ids if isinstance(value, str) and value}


def is_turn_start(entry):
    if entry.get("type") != "user":
        return False
    is_named = isinstance(entry.get("origin"), dict) or isinstance(entry.get("promptSource"), str)

    return is_named or get_message_text(entry).startswith(COMMAND_START)


def get_parts(entry, kind):
    content = get_content(entry)
    if not isinstance(content, list):
        return []

    return [part for part in content if isinstance(part, dict) and part.get("type") == kind]


def get_after_steps_ids(entry):
    """The calls whose output lists the user's own steps after the anchor."""
    return {
        part["tool_use_id"] for part in get_parts(entry, "tool_result")
        if isinstance(part.get("tool_use_id"), str)
        and AFTER_STEPS_LINE in get_content_text(part.get("content")).split("\n")
    }


def set_calls(walk, entry):
    """Whether the entry holds a call that works on the task. The command that lists steps after the anchor makes the
    calls after it, in the same turn, the anchor's own."""
    is_work = False
    for part in get_parts(entry, "tool_use"):
        given = part.get("input") if isinstance(part.get("input"), dict) else {}
        own = OWN_SCRIPT.match(get_command(given))
        if own and own.group("name") == "anchor-steps" and part.get("id") in walk["after_steps"]:
            walk["calls_now"] = False
        elif part.get("name") in WORK_TOOLS and not is_anchor_call(walk, given):
            is_work = True

    return is_work


def is_anchor_call(walk, given):
    if given.get("file_path") in (walk["note"], walk["index"]):
        return True
    command = get_command(given)
    is_single = MORE_COMMANDS.search(QUOTED.sub("", command.replace("2>&1", ""))) is None

    return is_single and bool(OWN_SCRIPT.match(command) or OWN_GIT.match(command))


def get_command(given):
    command = given.get("command")

    return command.strip() if isinstance(command, str) else ""


def get_after(
    walk,
    marker,
    seen,
):
    """The words on the work after the save, for the model and for the user, or None: none, or a clear by the mod."""
    count, end = walk["count"], walk["end"]
    is_whole = end == "reached"
    seen["after"] = count if count or is_whole else end
    if count and not is_whole:
        seen["after_end"] = end
    if end == "error":
        seen["after_error"] = walk["error"]
    if count:
        noun = "message" if count == 1 else "messages"
        words = f"{count} {noun}" if is_whole else f"at least {count} {noun}"
        return {"model": AFTER_SENT.format(words), "user": USER_AFTER_SENT.format(words)}
    if walk["calls_later"]:
        seen["went_on"] = True
        return {"model": AFTER_WENT_ON, "user": AFTER_WENT_ON}
    if is_whole and not walk["calls_now"]:
        return None
    if is_cleared_by_mod(marker):
        seen["cleared_by"] = "mod"
        return None
    if walk["calls_now"]:
        seen["went_on"] = True
        return {"model": AFTER_WENT_ON, "user": AFTER_WENT_ON}

    return {"model": AFTER_UNCHECKED, "user": USER_AFTER_UNCHECKED}
