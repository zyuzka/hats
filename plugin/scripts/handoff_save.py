"""The save, check, where and new commands.

Part of handoff.py, which holds the contract of the whole hook."""
import hashlib
import json
import os
import time
from datetime import datetime, timezone

from handoff_check import checked_counted, get_verdict_line, problem_lines
from handoff_clock import test_pause
from handoff_consts import (
    CALL_TIMEOUT_S,
    NAME_TRIES,
    SECRET_LINE,
    SESSION_ID,
    SLUG,
    SLUG_LIMIT,
    SOURCE_SIZE_LIMIT,
    TOPIC_LIMIT,
)
from handoff_created import (
    create_created_record,
    get_created_record,
    is_created_place,
    is_use_announced,
    set_note_time,
    set_saved_record,
)
from handoff_files import read_regular, same_path, usable
from handoff_index import get_index_lock, get_index_wait, set_index
from handoff_markers import enabled, get_shown_age, handed_file, load_markers, marker_file, saved_time
from handoff_marks import get_note_key
from handoff_paths import (
    allowed_note,
    get_notes_root,
    get_project_folder,
    is_memory_folder,
    memory_root,
    state_dir,
)
from handoff_proc import claude_process, find_work_folder, get_pid_state, get_verdict
from handoff_runlog import write_trace
from handoff_secrets import find_secrets, get_found_lines, get_line_kinds, get_topic_withheld, get_withheld
from handoff_text import cap_chars
from hats_common import get_no_root_line, write_text_whole


def read_note(path, limit):
    try:
        if not usable(path) or not os.path.isfile(path):
            return None, None
        with open(path, "rb") as f:
            data = f.read(limit + 1)
    except (OSError, ValueError):
        return None, None
    if len(data) > limit:
        return None, None
    text = data.decode("utf-8", errors="replace").replace("\r\n", "\n").replace("\r", "\n")

    return text, hashlib.sha256(data).hexdigest()


def cmd_save(args):
    given = os.path.normpath(os.path.abspath(os.path.expanduser(args.note)))
    announce_save(given)
    proc = claude_process()
    if not proc:
        print("handoff: no Claude process above this command — marker not written")
        return 1
    cwd = find_work_folder(args.cwd, proc)
    if not enabled(cwd):
        print(get_withheld(f"handoff is off for {cwd} — marker not written"))
        return 0
    note = allowed_note(given, cwd)
    if note is None:
        print(get_withheld(get_refused_note_line(cwd, given)))
        return 1
    path = os.path.join(state_dir(), marker_file(*proc))
    saved = save_locked(
        args,
        proc,
        cwd,
        note,
        path,
    )
    if saved["error"]:
        print(get_withheld(saved["error"]))
        return 1
    text = saved["text"]
    shown_age = get_shown_age()
    retired, expired = remove_closed_markers(path, note, shown_age)
    print(get_withheld(f"marker: {path}"))
    if retired:
        print(f"removed markers of closed sessions with the same note: {retired}")
    if expired:
        print(f"removed markers of closed sessions saved more than {shown_age.days} days ago "
              f"or at an unreadable time: {expired}")
    print(get_withheld("\n".join(saved["index"])))
    spans = find_secrets(text)
    problems, claims = checked_counted(text, cwd, os.path.realpath(note), get_line_kinds(text, spans))
    if problems:
        print("not verified in the note:")
        print("\n".join(problem_lines(problems)))
    else:
        print(get_verdict_line(claims))
    print_secret_lines(text, spans)
    return 0


def save_locked(
    args,
    proc,
    cwd,
    note,
    path,
):
    real = os.path.realpath(note)
    try:
        os.makedirs(state_dir(), exist_ok=True)
    except OSError as error:
        return {"error": f"handoff: marker not written: {error}"}
    lock, lock_error = get_index_lock(os.path.dirname(real), get_index_wait())
    try:
        text, sha = read_note(note, SOURCE_SIZE_LIMIT)
        if text is None:
            return {"error": f"handoff: could not read the note {note}"}
        marker = get_new_marker(
            args,
            proc,
            cwd,
            note,
            sha,
        )
        try:
            write_text_whole(
                state_dir(),
                os.path.basename(path),
                json.dumps(marker, ensure_ascii=False, indent=1),
                before_replace=test_pause,
            )
        except (OSError, ValueError) as error:
            return {"error": f"handoff: marker not written: {error}"}
        record_error = set_saved_record(real, marker)
        if record_error:
            set_note_time("save", real)
            write_trace({"command": "save", "outcome": "record-not-updated", "error": record_error}, time.monotonic())

        return {"error": None, "text": text, "index": set_index(note, marker, lock_error)}
    finally:
        if lock is not None:
            os.close(lock)


def announce_save(given):
    real = os.path.realpath(given)
    if not is_created_place(real) or get_created_record(get_note_key(real))[0] == "absent":
        return
    if not is_use_announced():
        set_note_time("save", real)


def get_new_marker(
    args,
    proc,
    cwd,
    note,
    sha,
):
    marker = {
        "pid": proc[0],
        "started": proc[1],
        "cwd": cwd,
        "note": note,
        "topic": get_saved_topic(args.topic),
        "saved_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "sha256": sha,
    }
    session = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if SESSION_ID.fullmatch(session):
        marker["session"] = session

    return marker


def is_dead(marker):
    return get_verdict(get_pid_state(marker["pid"], time.monotonic() + CALL_TIMEOUT_S), marker) == "dead"


def remove_closed_markers(
    path,
    note,
    shown_age,
):
    retired = 0
    expired = 0
    now = datetime.now(timezone.utc)
    for other in load_markers():
        if other["_path"] == path:
            continue
        when = saved_time(other)
        old = when is None or now - when > shown_age
        if not (old or same_path(other["note"], note)) or not is_dead(other):
            continue
        try:
            os.remove(other["_path"])
        except OSError:
            continue
        if old:
            expired += 1
        else:
            retired += 1
        try:
            os.remove(handed_file(other))
        except OSError:
            pass

    return retired, expired


def get_saved_topic(topic):
    withheld = " ".join(get_withheld(topic, keep_breaks=False).split())

    return get_topic_withheld(cap_chars(get_withheld(withheld), TOPIC_LIMIT))


def print_secret_lines(text, spans):
    for line, kind in get_found_lines(text, spans):
        print(SECRET_LINE.format(line, kind))


def get_refused_note_line(cwd, given):
    root = get_notes_root()
    memory = f"<Claude config>/projects/<folder>/memory/<name>.md, and {given} is not; marker not written"
    if root is None:
        return f"{get_no_root_line('handoff')}: the note must be a file {memory}"
    own = os.path.join(root, get_project_folder(cwd))

    return f"handoff: the note must be a file {own}/<name>.md (the folder `where` prints) or {memory}"


def create_notes_folder(cwd):
    root = get_notes_root()
    if root is None:
        return None, get_no_root_line("handoff")
    path = os.path.join(root, get_project_folder(cwd))
    try:
        os.makedirs(root, 0o700, exist_ok=True)
        os.makedirs(path, 0o700, exist_ok=True)
    except OSError as error:
        return None, f"handoff: could not create the notes folder {path}: {error}"

    return path, None


def cmd_where(args):
    cwd = find_work_folder(args.cwd, None if args.cwd else claude_process())
    path, error = create_notes_folder(cwd)
    if error:
        print(get_withheld(error))
        return 1
    print(get_withheld(path))

    return 0


def find_memory_folder(given):
    if not usable(given):
        return None, f"handoff: {given!r} is not an existing memory folder — no note created"
    folder = os.path.expanduser(given)
    if not is_memory_folder(folder):
        return None, (f"handoff: {given!r} is not an existing memory folder: its real path "
                      f"{os.path.realpath(folder)} is not an existing folder {memory_root()}/<project>/memory "
                      f"— no note created")

    return folder, None


def create_note(folder, slug):
    for number in range(1, NAME_TRIES + 1):
        name = f"resume-{slug}.md" if number == 1 else f"resume-{slug}-{number}.md"
        path = os.path.join(folder, name)
        if os.path.lexists(path):
            continue
        test_pause()
        try:
            fd = os.open(
                path,
                os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                0o600,
            )
            os.close(fd)
        except FileExistsError:
            continue
        except OSError as error:
            return None, f"handoff: could not create the note {path}: {error}"
        return path, None

    return None, f"handoff: resume-{slug}.md and -2 to -{NAME_TRIES} are all taken in {folder} — no note created"


def is_good_slug(slug):
    return (
        SLUG.fullmatch(slug) is not None
        and len(slug) <= SLUG_LIMIT
        and slug != "index"
    )


def cmd_new(args):
    if not is_good_slug(args.slug):
        print(f"handoff: the slug must be lowercase latin letters and digits, words joined by single hyphens, "
              f"up to {SLUG_LIMIT} characters, and not \"index\"; {get_withheld(args.slug)!r} is not — no note created")
        return 1
    spans = find_secrets(args.slug)
    if spans:
        print(f"handoff: the slug holds a possible secret ({spans[0][2]}) — no note created")
        return 1
    cwd = find_work_folder(args.cwd, None if args.cwd else claude_process())
    if args.memory is None:
        folder, error = create_notes_folder(cwd)
    else:
        folder, error = find_memory_folder(args.memory)
    if error:
        print(get_withheld(error))
        return 1
    path, error = create_note(folder, args.slug)
    if error:
        print(get_withheld(error))
        return 1
    if allowed_note(path, cwd) != os.path.realpath(path):
        try:
            os.remove(path)
            removed = "removed"
        except OSError as error:
            removed = f"not removed: {error.strerror or error}"
        print(get_withheld(f"handoff: the created note {path} did not pass the note check — {removed}; no note created"))
        return 1
    record_error = create_created_record(os.path.realpath(path))
    if record_error:
        write_trace({"command": "new", "outcome": "record-not-written", "error": record_error}, time.monotonic())
    print(get_withheld(path))

    return 0


def cmd_check(args):
    note = os.path.realpath(os.path.expanduser(args.note))
    text = read_regular(note, SOURCE_SIZE_LIMIT)
    if text is None:
        print(get_withheld(f"handoff: could not read {args.note}"))
        return 1
    spans = find_secrets(text)
    base = os.path.realpath(os.path.expanduser(args.cwd or os.getcwd()))
    problems, claims = checked_counted(text, base, note, get_line_kinds(text, spans))
    if not problems and not spans:
        print(get_verdict_line(claims))
        return 0
    print("\n".join(problem_lines(problems)) if problems else get_verdict_line(claims))
    print_secret_lines(text, spans)
    return 1
