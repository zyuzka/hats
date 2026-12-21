"""Text helpers: cutting, UTF-16 units, hidden characters, the shown topic.

Part of handoff.py, which holds the contract of the whole hook."""
import json
import re
import unicodedata

from handoff_consts import CONTROL, LINE_BREAK, TOPIC_LIMIT, TRACE_FIELD_LIMIT, USER_LINE_CONTROL
from handoff_secrets import get_head_whole, get_tail_whole, get_withheld


def clip(value):
    return value[:TRACE_FIELD_LIMIT] if isinstance(value, str) else None


def body_start(lines):
    if lines and lines[0].strip() == "---":
        for i in range(1, len(lines)):
            if lines[i].strip() == "---":
                return i + 1
    return 0


def bounded_in(want, have):
    left = ""
    if want[0].isdigit():
        left = r"(?<![\w.,\-−])"
    elif want[0].isalnum():
        left = r"(?<!\w)"
    right = r"(?!\w)(?![.,]\d)" if want[-1].isalnum() else ""
    return re.search(left + re.escape(want) + right, have) is not None


def cap_utf16(text, limit):
    encoded = text.encode("utf-16-le")
    if len(encoded) // 2 <= limit:
        return text

    return get_head_whole(text, encoded[:limit * 2].decode("utf-16-le", errors="ignore"))


def is_hidden_char(ch):
    code = ord(ch)
    return (
        unicodedata.category(ch) in USER_LINE_CONTROL
        or 0x202A <= code <= 0x202E
        or 0x2066 <= code <= 0x2069
    )


def get_shown(text):
    """text without hidden characters, checked for secrets again: a hidden character may have split one."""
    return get_withheld("".join(ch for ch in text if not is_hidden_char(ch)))


def get_topic(marker):
    return cap_chars(get_shown(marker["topic"]), TOPIC_LIMIT)


def get_model_text(text):
    return get_withheld("".join(ch for ch in LINE_BREAK.sub(" ", text) if unicodedata.category(ch) != "Cs"))


def get_model_path(path):
    escaped = LINE_BREAK.sub(lambda match: match.group().encode("unicode_escape").decode("ascii"), get_withheld(path))

    return "".join(f"\\u{ord(ch):04x}" if unicodedata.category(ch) == "Cs" else ch for ch in escaped)


def get_model_topic(marker):
    return cap_chars(get_model_text(marker["topic"]), TOPIC_LIMIT)


def cap_chars(text, limit):
    return get_head_whole(text, text[:limit])


def get_safe(text):
    return get_withheld(text)


def cap_middle(text, limit):
    if get_units(text) <= limit:
        return text
    head = cap_utf16(text, limit // 3)
    room = max(0, limit - get_units(head) - 1)
    encoded = text.encode("utf-16-le")
    tail = encoded[len(encoded) - room * 2:].decode("utf-16-le", errors="ignore") if room else ""
    tail = get_tail_whole(text, tail)

    return f"{head}…{tail}"


def get_note_noun(count):
    return "note" if count == 1 else "notes"


def get_units(text):
    return len(text.encode("utf-16-le")) // 2


def get_json_bytes(data):
    return json.dumps(data, ensure_ascii=False).encode("utf-8") + b"\n"


def get_plain(text):
    return "".join(ch for ch in text if unicodedata.category(ch) not in CONTROL)


def is_indexable(name):
    return not any(ch in "<>/" for ch in name) and get_plain(name) == name
