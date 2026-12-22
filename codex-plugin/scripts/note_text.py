"""Text helpers of the Codex hooks of Hats: line breaks, hidden characters and the text for the model.

They match the Claude plugin's handoff_text.py, and window.test.sh compares the two copies."""
import re
import unicodedata

from note_secrets import get_head_whole, get_tail_whole, get_withheld

LINE_BREAK = re.compile("(\r\n|[\n\r\x0b\x0c\x1c\x1d\x1e\x85\u2028\u2029])")
HIDDEN = {
    "Cc",
    "Cs",
    "Zl",
    "Zp",
}


def is_hidden(ch):
    code = ord(ch)

    return (
        unicodedata.category(ch) in HIDDEN
        or 0x202A <= code <= 0x202E
        or 0x2066 <= code <= 0x2069
    )


def get_shown(text):
    """text without hidden characters, withheld before they go and after: one may end a secret or split it."""
    return get_withheld("".join(ch for ch in get_withheld(text) if not is_hidden(ch)))


def get_model_text(text):
    return get_withheld("".join(ch for ch in LINE_BREAK.sub(" ", get_withheld(text, keep_breaks=False)) if unicodedata.category(ch) != "Cs"))


def get_model_path(path):
    escaped = LINE_BREAK.sub(lambda match: match.group().encode("unicode_escape").decode("ascii"), get_withheld(path))

    return "".join(f"\\u{ord(ch):04x}" if unicodedata.category(ch) == "Cs" else ch for ch in escaped)


def get_units(text):
    return len(text.encode("utf-16-le")) // 2


def cap_utf16(text, limit):
    encoded = text.encode("utf-16-le")
    if len(encoded) // 2 <= limit:
        return text

    return get_head_whole(text, encoded[:limit * 2].decode("utf-16-le", errors="ignore"))


def cap_middle(text, limit):
    if get_units(text) <= limit:
        return text
    head = cap_utf16(text, limit // 3)
    room = max(0, limit - get_units(head) - 1)
    encoded = text.encode("utf-16-le")
    tail = encoded[len(encoded) - room * 2:].decode("utf-16-le", errors="ignore") if room else ""
    tail = get_tail_whole(text, tail)

    return f"{head}…{tail}"
