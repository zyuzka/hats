"""The user's last messages from the session journal Claude Code wrote, for the block above the note's frame.

Part of handoff.py, which holds the contract of the whole hook."""
import json
import os
import re
import stat
import time

import handoff_state
from handoff_consts import (
    CHECK_SPARE_S,
    REQUEST_AGENT,
    REQUEST_USER,
    REQUESTS_ANCHOR_WORDS,
    REQUESTS_BLOCK_LIMIT,
    REQUESTS_BUDGET_S,
    REQUESTS_DATA,
    REQUESTS_END,
    REQUESTS_NOT_TYPED,
    REQUESTS_OPEN,
    REQUESTS_PAIR_LIMIT,
    REQUESTS_READ_LIMIT,
    REQUESTS_READ_STEP,
    REQUESTS_SKIPPED,
    REQUESTS_SOURCES,
    REQUESTS_SYNTHETIC_MODEL,
    REQUESTS_SYNTHETIC_TEXTS,
    REQUESTS_TEXT_LIMIT,
    REQUESTS_USER_LIMIT,
    REQUESTS_USER_LINE,
    SESSION_ID,
)
from handoff_files import usable
from handoff_secrets import get_withheld
from handoff_text import cap_middle, get_model_text, get_shown, get_units

PASTE = re.compile(r'<pasted_content id="([^"\n]{0,64})">.*?</pasted_content id="\1">', re.DOTALL)
PASTE_OPEN = "<pasted_content"
PASTE_SHOWN = "[pasted text, not shown]"
PARAGRAPH_BREAK = re.compile(r"\n[ \t]*\n")
WHITESPACE = re.compile(r"\s+")


def find_requests(data, marker, session, seen):
    """The block's lines and the user's last message, or None; seen["requests"] says what happened."""
    path, reason = find_journal(
        data,
        marker,
        session,
    )
    if path is None:
        seen["requests"] = reason
        return None
    try:
        pairs = find_pairs(path, get_until())
    except TimeoutError:
        seen["requests"] = "late"
        return None
    except Exception as error:
        seen.update(requests="error", requests_error=type(error).__name__)
        return None
    if pairs is None:
        seen["requests"] = "no-journal"
        return None
    lines, shown = get_block(pairs, "Claude Code")
    if lines is None:
        seen["requests"] = "none"
        return None
    seen["requests"] = shown

    return {
        "lines": lines,
        "last": pairs[-1][1],
    }


def get_until():
    until = time.monotonic() + REQUESTS_BUDGET_S
    if handoff_state.deadline is None:
        return until

    return min(until, handoff_state.deadline - CHECK_SPARE_S)


def find_journal(
    data,
    marker,
    session,
):
    old = marker.get("session")
    if not isinstance(old, str) or not SESSION_ID.fullmatch(old):
        return None, "no-session"
    if old == session:
        return None, "same-session"
    given = data.get("transcript_path")
    if not usable(given) or not os.path.isabs(given):
        return None, "no-transcript-path"

    return os.path.join(os.path.dirname(given), old + ".jsonl"), None


def get_open_journal(path):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except OSError:
        return None, None
    try:
        info = os.fstat(fd)
    except OSError:
        os.close(fd)
        return None, None
    if not stat.S_ISREG(info.st_mode):
        os.close(fd)
        return None, None

    return fd, info.st_size


def get_lines_from_end(
    fd,
    size,
    until,
):
    """Complete lines from the end of the file, newest first; each block is read once, at most the read limit.

    A line cut by the read limit is skipped. Raises TimeoutError past `until`, and OSError when a block comes
    back short (the file shrank while it was read)."""
    end = size
    rest = b""
    read = 0
    while end > 0 and read < REQUESTS_READ_LIMIT:
        if time.monotonic() >= until:
            raise TimeoutError
        step = min(REQUESTS_READ_STEP, end, REQUESTS_READ_LIMIT - read)
        chunk = os.pread(
            fd,
            step,
            end - step,
        )
        if len(chunk) != step:
            raise OSError(f"short read: {len(chunk)} of {step} bytes at {end - step}")
        read += step
        end -= step
        lines = (chunk + rest).split(b"\n")
        rest = lines[0]
        for line in reversed(lines[1:]):
            yield line
    if end == 0:
        yield rest


def find_pairs(path, until):
    """Up to three [paragraph or None, message] pairs, oldest first; None when the journal cannot be opened.

    Raises TimeoutError past `until`."""
    fd, size = get_open_journal(path)
    if fd is None:
        return None
    try:
        pairs = find_walked_pairs(get_lines_from_end(
            fd,
            size,
            until,
        ))
        if time.monotonic() >= until:
            raise TimeoutError
        return pairs
    finally:
        os.close(fd)


def find_walked_pairs(lines):
    entries = {}
    walk = {
        "at": None,
        "started": False,
        "done": False,
        "pairs": [],
        "waiting": None,
    }
    for line in lines:
        entry = get_entry(line)
        if entry is None:
            continue
        entries[entry["uuid"]] = entry
        if not walk["started"]:
            walk.update(at=entry["uuid"], started=True)
        set_walk_advanced(walk, entries)
        if is_walk_done(walk):
            break

    return list(reversed(walk["pairs"]))


def set_walk_advanced(walk, entries):
    while walk["at"] in entries and not walk["done"]:
        entry = entries.pop(walk["at"])
        walk["at"] = entry["parent"]
        set_walk_step(walk, entry)


def is_walk_done(walk):
    return walk["done"] or walk["at"] is None


def set_walk_step(walk, entry):
    if entry["kind"] == "user" and len(walk["pairs"]) == REQUESTS_PAIR_LIMIT:
        walk["done"] = True
    elif entry["kind"] == "user":
        walk["waiting"] = [
            None,
            entry["text"],
        ]
        walk["pairs"].append(walk["waiting"])
    elif entry["kind"] == "agent" and walk["waiting"] is not None:
        walk["waiting"][0] = entry["text"]
        walk["waiting"] = None
        walk["done"] = len(walk["pairs"]) == REQUESTS_PAIR_LIMIT


def get_entry(line):
    try:
        entry = json.loads(line)
    except (ValueError, RecursionError):
        return None
    if not isinstance(entry, dict) or entry.get("isSidechain") is True:
        return None
    uuid = entry.get("uuid")
    if not isinstance(uuid, str) or not uuid:
        return None
    parent = entry.get("parentUuid") or entry.get("logicalParentUuid")

    return {
        "uuid": uuid,
        "parent": parent if isinstance(parent, str) and parent else None,
        "kind": get_kind(entry),
        "text": get_entry_text(entry),
    }


def is_typed_by_user(entry):
    origin = entry.get("origin")
    return (
        entry.get("type") == "user"
        and isinstance(origin, dict)
        and origin.get("kind") == "human"
        and entry.get("promptSource") in REQUESTS_SOURCES
        and entry.get("isMeta") is not True
    )


def get_kind(entry):
    if is_typed_by_user(entry):
        return "user" if is_request_text(get_message_text(entry).strip()) else "other"
    text = get_message_text(entry).strip()
    if is_seen_answer(entry) and text not in REQUESTS_SYNTHETIC_TEXTS and get_last_paragraph(text):
        return "agent"

    return "other"


def is_request_text(text):
    return bool(text) and not text.startswith(REQUESTS_NOT_TYPED) and text.casefold() not in REQUESTS_ANCHOR_WORDS


def is_seen_answer(entry):
    message = entry.get("message")
    return (
        entry.get("type") == "assistant"
        and isinstance(message, dict)
        and message.get("model") != REQUESTS_SYNTHETIC_MODEL
        and entry.get("isApiErrorMessage") is not True
    )


def get_entry_text(entry):
    text = get_message_text(entry)
    if entry.get("type") == "assistant":
        return get_last_paragraph(get_withheld(text, keep_breaks=False))

    return get_withheld(get_without_pastes(text), keep_breaks=False).strip()


def get_without_pastes(text):
    kept = PASTE.sub(PASTE_SHOWN, text)
    opened = kept.find(PASTE_OPEN)

    return kept if opened < 0 else kept[:opened] + PASTE_SHOWN


def get_message_text(entry):
    message = entry.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    if isinstance(content, str):
        return content
    if not isinstance(content, list):
        return ""
    parts = [part.get("text") for part in content if isinstance(part, dict) and part.get("type") == "text"]

    return "\n\n".join(part for part in parts if isinstance(part, str))


def get_last_paragraph(text):
    paragraphs = [piece.strip() for piece in PARAGRAPH_BREAK.split(text.replace("\r\n", "\n"))]
    kept = [piece for piece in paragraphs if piece]

    return kept[-1] if kept else ""


def get_item(text):
    return cap_middle(get_model_text(text), REQUESTS_TEXT_LIMIT)


def get_pair_lines(pair):
    paragraph, request = pair
    agent = [
        REQUEST_AGENT + get_item(paragraph),
    ] if paragraph else []

    return agent + [
        REQUEST_USER + get_item(request),
    ]


def get_block(pairs, writer):
    """The block's lines and the number of pairs in it; older pairs go whole until it fits the limit."""
    for dropped in range(len(pairs)):
        kept = [line for pair in pairs[dropped:] for line in get_pair_lines(pair)]
        skipped = [
            REQUESTS_SKIPPED.format(dropped),
        ] if dropped else []
        lines = [
            REQUESTS_OPEN,
            *skipped,
            *kept,
            REQUESTS_END,
            REQUESTS_DATA.format(writer),
        ]
        if get_units("\n".join(lines)) <= REQUESTS_BLOCK_LIMIT:
            return lines, len(pairs) - dropped

    return None, 0


def get_user_request_line(request):
    shown = get_shown(WHITESPACE.sub(" ", request))

    return REQUESTS_USER_LINE.format(cap_middle(shown, REQUESTS_USER_LIMIT))
