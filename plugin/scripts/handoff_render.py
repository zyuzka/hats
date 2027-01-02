"""The text the model gets: the note's head, its excerpt and the list of closed sessions.

Part of handoff.py, which holds the contract of the whole hook."""
import os

from handoff_check import checked_counted, get_verdict_line, problem_lines, state_lines
from handoff_consts import (
    ALL_VERIFIED,
    CUT_LINE,
    HEAD_LIMIT,
    LINE_BREAK,
    LIST_DATA,
    LIST_HEAD,
    LIST_SECRET_END,
    LIST_SECRET_LEFT_OUT,
    LIST_SECRET_MARK,
    LIST_SECRET_RULE,
    MARK_INDENT,
    NO_ROOM_LINE,
    NOTE_DATA,
    NOTE_END,
    NOTE_OPEN,
    NOTE_SECRET_DATA,
    NOTE_SECRET_LINE,
    NOTHING_CHECKED,
    NOW_HEADING,
    OUTPUT_LIMIT,
    OWN_EDITED,
    OWN_FIRST,
    OWN_FIRST_AFTER,
    OWN_LIMIT,
    QUOTE,
    SESSION_ID,
    SOURCE_SIZE_LIMIT,
    SAVED_AT_LIMIT,
    SECRET_CUT_LINE,
    TAIL_LINE_LIMIT,
    UNREADABLE_NOTE,
    USER_LINE_LIMIT,
    USER_LINE_START,
)
from handoff_files import read_regular
from handoff_secrets import find_secrets, get_found_lines, get_line_kinds, get_withheld
from handoff_text import (
    body_start,
    cap_middle,
    cap_utf16,
    get_model_path,
    get_model_text,
    get_model_topic,
    get_note_noun,
    get_shown,
    get_topic,
    get_units,
)


def note_head(text, cut=CUT_LINE):
    return find_head(text, cut)[0]


def find_head(text, cut):
    """The NOW section, or the start of the note, and whether it was longer than HEAD_LIMIT."""
    is_cut = False
    lines = text.split("\n")
    lines = lines[body_start(lines):]
    now = next((i for i, line in enumerate(lines) if NOW_HEADING.match(line)), None)
    kept = []
    size = 0
    headings = 0
    for i, line in enumerate(lines[now or 0:]):
        if line.startswith("## "):
            headings += 1
            if (now is not None and i > 0) or headings == 2:
                break
        if size + len(line) + 1 > HEAD_LIMIT:
            kept.append(cut)
            is_cut = True
            break
        kept.append(line)
        size += len(line) + 1
    pieces = LINE_BREAK.split("\n".join(kept).rstrip())
    first = next((i for i in range(0, len(pieces), 2) if pieces[i].strip()), len(pieces))

    return "".join(pieces[first:]), is_cut


def fetch_hint(facts):
    if any("no fetch" in fact for fact in facts):
        if all(" origin/" in fact for fact in facts if "no fetch" in fact):
            return ["origin/* refs were compared with local refs; what the server has now needs `git fetch`."]
        return ["Remote refs were compared with local refs; what the server has now needs `git fetch`."]
    return []


def get_saved_at(marker):
    return get_model_text(marker["saved_at"])[:SAVED_AT_LIMIT]


def get_quoted(text):
    if not text:
        return text
    pieces = LINE_BREAK.split(text)

    return "".join(QUOTE + piece if index % 2 == 0 else piece for index, piece in enumerate(pieces))


def get_fitted_excerpt(excerpt, limit, cut=CUT_LINE):
    if get_units(excerpt) <= limit:
        return excerpt
    kept = cap_utf16(excerpt, max(0, limit - get_units(cut) - 1))
    breaks = list(LINE_BREAK.finditer(kept))
    if breaks:
        kept = kept[:breaks[-1].start()]
    if not kept.startswith(QUOTE) or kept == QUOTE:
        return cut

    return f"{kept}\n{cut}"


def get_tail_line(line):
    return cap_middle(get_model_text(line), TAIL_LINE_LIMIT)


def get_state(facts, shown):
    if not facts:
        return []

    return ["State compared with the system:", *shown, *fetch_hint(facts)]


def get_tail(problems, claims, checks, state, data=NOTE_DATA):
    if problems:
        verdict = ["Not verified (check against the source before relying on it):", *checks]
    else:
        verdict = [get_verdict_line(claims)]

    return [NOTE_END, *verdict, *state, data]


def get_rest_line(text, spans):
    if not spans:
        return "read the rest in the file."

    return NOTE_SECRET_LINE.format(*get_found_lines(text, spans)[0]) + "."


def get_own_first(marker):
    """The first line for the model; marker["_after"] and ["_edited"] say what happened after the save."""
    edited = OWN_EDITED if marker.get("_edited") else ""
    head = [
        get_model_topic(marker),
        get_saved_at(marker),
        edited,
    ]
    path = get_model_path(marker["note"])
    if marker.get("_after"):
        return OWN_FIRST_AFTER.format(*head, marker["_after"]["model"], path)

    return OWN_FIRST.format(*head, path)


def render_own(marker, text):
    spans = find_secrets(text)
    kinds = get_line_kinds(text, spans)
    data, cut = (NOTE_SECRET_DATA, SECRET_CUT_LINE) if spans else (NOTE_DATA, CUT_LINE)
    head = [
        get_own_first(marker),
        *(marker.get("_requests") or {}).get("lines", []),
        f"Below is the NOW section (or the start of the note); {get_rest_line(text, spans)}",
        NOTE_OPEN,
    ]
    problems, claims = checked_counted(text, marker["cwd"], os.path.realpath(marker["note"]), kinds)
    checks = [get_tail_line(line) for line in problem_lines(problems)]
    facts = state_lines(text, kinds)
    shown = [get_tail_line(fact) for fact in facts]
    tail = get_tail(problems, claims, checks, get_state(facts, shown), data)
    cut_checks = len(checks)
    cut_facts = len(shown)
    while (checks or shown) and get_units("\n".join(head + tail)) + get_units(QUOTE + cut) + 2 > OWN_LIMIT:
        (checks or shown).pop()
        checks_more = [NO_ROOM_LINE] if len(checks) < cut_checks else []
        facts_more = [NO_ROOM_LINE] if len(shown) < cut_facts else []
        tail = get_tail(problems, claims, checks + checks_more, get_state(facts, shown + facts_more), data)
    room = OWN_LIMIT - get_units("\n".join(head + tail)) - 2
    section, is_cut = find_head(get_withheld(text, spans), cut)
    quoted = get_quoted(section)
    excerpt = get_fitted_excerpt(quoted, room, QUOTE + cut)
    marker["_cut"] = is_cut or excerpt != quoted

    return "\n".join(head + ([excerpt] if excerpt else []) + tail)


def get_list_head(is_any_marked, left_out=()):
    rule = LIST_SECRET_RULE if is_any_marked else ""
    missing = LIST_SECRET_LEFT_OUT.format(", ".join(f"note {index}" for index in left_out)) if left_out else ""

    return LIST_HEAD + rule + missing + LIST_DATA


def is_marked(block):
    return bool(block) and block[0].endswith(LIST_SECRET_END)


def get_list_blocks(markers):
    blocks = [[get_list_head(False)]]
    all_facts = []
    for index, marker in enumerate(markers, 1):
        text = read_regular(marker["note"], SOURCE_SIZE_LIMIT)
        topic = get_model_text(marker['topic'])
        out = [f"{index}. \"{topic}\" — saved {get_saved_at(marker)}: {get_model_path(marker['note'])}"]
        if text is None:
            out.append(f"   {UNREADABLE_NOTE}: no permission, over the size limit or not a regular file")
            blocks.append(out)
            continue
        spans = find_secrets(text)
        kinds = get_line_kinds(text, spans)
        if spans:
            out[0] += LIST_SECRET_MARK.format(*get_found_lines(text, spans)[0])
            blocks[0] = [get_list_head(True)]
        problems, claims = checked_counted(text, marker["cwd"], os.path.realpath(marker["note"]), kinds)
        if not problems:
            out.append(f"   {get_verdict_line(claims)}")
        elif problems[0][0] is None:
            out.append(f"   {problems[0][1]}")
        else:
            out.append(f"   unverified lines: {len(problems)}")
        facts = state_lines(text, kinds)
        all_facts.extend(facts)
        out.extend("   " + get_tail_line(fact) for fact in facts)
        blocks.append(out)
    blocks.append(fetch_hint(all_facts))
    if get_units(get_joined(blocks)) > OUTPUT_LIMIT:
        verdicts = {f"   {ALL_VERIFIED}", f"   {NOTHING_CHECKED}"}
        blocks = [[line for line in block if line not in verdicts] for block in blocks]
    return blocks


def get_list_text(blocks, marks=None):
    """The list for the model within OUTPUT_LIMIT; a note marked as holding a possible secret goes whole or not
    at all, and the head names the ones left out. marks are lines that find_model_marks found room for."""
    kept = get_kept(blocks, find_left_out(blocks), marks)

    return cap_utf16(get_joined(*kept), OUTPUT_LIMIT)


def find_left_out(blocks):
    left_out = []
    while True:
        found = find_marked_over_limit(blocks, left_out)
        if found is None:
            return left_out
        left_out = sorted([*left_out, found])


def get_kept(
    blocks,
    left_out,
    marks=None,
    last=None,
):
    kept, kept_marks = [[get_list_head(True, left_out)] if left_out else blocks[0]], []
    for index, block in enumerate(blocks[1:last], 1):
        if index not in left_out:
            kept.append(block)
            kept_marks.append(marks[index - 1] if marks and index <= len(marks) else None)

    return kept, kept_marks


def find_marked_over_limit(blocks, left_out):
    for index, block in enumerate(blocks[1:], 1):
        if index in left_out or not is_marked(block):
            continue
        kept = get_kept(
            blocks,
            left_out,
            None,
            index + 1,
        )
        if get_units(get_joined(*kept)) > OUTPUT_LIMIT:
            return index

    return None


def get_joined(blocks, marks=None):
    lines = []
    for index, block in enumerate(blocks):
        mark = marks[index - 1] if marks and 0 < index <= len(marks) else None
        lines.extend(block[:1] + ([mark] if mark else []) + block[1:])

    return "\n".join(lines)


def get_receiver(session):
    return f"session {session}" if SESSION_ID.fullmatch(session) else "another session"


def get_unlisted_line(unchecked):
    if unchecked:
        return f"{USER_LINE_START} could not check {unchecked} {get_note_noun(unchecked)} in time, none listed"

    return f"{USER_LINE_START} no notes from closed sessions in this folder"


def get_list_line(
    markers,
    hidden,
    unchecked,
    marks=(),
):
    found = len(markers) + hidden
    head = f"{USER_LINE_START} {found} {get_note_noun(found)} from closed sessions in this folder:"
    items = [f"{index}. \"{get_topic(marker)}\" — {get_shown(marker['note'])}" for index, marker in enumerate(markers, 1)]
    items = [item + (f"\n{MARK_INDENT}{mark}" if mark else "") for item, mark in zip(items, list(marks) + [None] * len(items))]
    tail = f"\ncould not check {unchecked} more {get_note_noun(unchecked)} in time" if unchecked else ""
    for kept in range(len(items), -1, -1):
        dropped = len(items) - kept + hidden
        more = f"\nand {dropped} more" if dropped else ""
        read = sum(1 for mark in marks[kept:] if mark)
        more += f", {read} of them being read by another session" if read else ""
        text = head + "".join("\n" + item for item in items[:kept]) + more + tail
        if len(text.encode("utf-16-le")) // 2 <= USER_LINE_LIMIT:
            return text

    return text
