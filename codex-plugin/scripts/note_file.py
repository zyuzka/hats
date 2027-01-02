"""The resume note of a Codex session as the hooks read it: its text with possible secrets withheld, where they were
found, and whether the whole file was read. note_back.py hands it back, window.py asks for a rewrite."""
import os
import stat

from note_secrets import find_secrets, get_found_lines, get_withheld

NOTE_LIMIT = 24000
READ_LIMIT = NOTE_LIMIT * 4 + 4


def read_note(path):
    """The note checked for possible secrets: {"text", "found", "whole", "mtime_ns"}, or None without a note."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        return None
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            return None
        data = os.read(fd, READ_LIMIT + 1)
    finally:
        os.close(fd)
    raw = data[:READ_LIMIT].decode("utf-8", errors="replace")
    spans = find_secrets(raw)
    text = get_withheld(raw, spans).strip()
    if not text and len(data) <= READ_LIMIT:
        return None

    return {
        "text": text,
        "found": get_found_lines(raw, spans),
        "whole": len(data) <= READ_LIMIT,
        "mtime_ns": info.st_mtime_ns,
    }
