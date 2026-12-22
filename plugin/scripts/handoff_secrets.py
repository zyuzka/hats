"""Possible secrets in a text: where they are, their kind, and the text with their values withheld.

The patterns follow the shape of the gitleaks rules; gitleaks itself is not used. No match means no match by
these patterns, not that the text holds no secret. A kind is the first row of KINDS whose pattern matched;
matches that overlap merge into one, of the kind of the earliest row among them. A private key runs from its
BEGIN line to its END line. Without an END before the next BEGIN it runs to the first line that does not
look like the body of a key, and a BEGIN line with no body after it is only a mention, not a key. Every
other pattern has a letter or digit boundary on both sides, except the password of an address. A long value
has no upper limit, and a key with hyphens inside holds a digit and a capital letter, as a random one does
and a folder name does not, so none is found in part. Time grows with the length of the text: the parts of a
JWT are looked for from the start of a run of its characters only (find_jwts).

An address holds a password when its first part has a colon and an @ follows. In doubt the text after the
colon is withheld. Three things are not taken for a password: a port (up to five digits before a slash, a
closing bracket, an apostrophe or a query with an equals sign), the path of an ssh address with a user
(ssh://git@host:path@tag), and anything past a double quote or a backtick, which end the address. So a
password that looks like such a port, or that holds one of these two signs, is not found.

Withholding puts MARK in place of the value and keeps every line break of the value after it, so line
numbers do not move; for a message or a line, which have no line numbers, keep_breaks=False drops them. A
cut of a text that holds a mark keeps the mark whole or drops it whole (get_head_whole, get_tail_whole). A
sign nobody sees (INVISIBLE) does not split a value: a text that holds one is searched with and without
them. A topic stored by an earlier version was cut to TOPIC_CUT characters before it was checked, so in a
topic of that length a literal start of a pattern at its end is withheld up to the end (get_topic_withheld);
a shorter topic was not cut and keeps its words. The password of an address is not checked by that rule.

This file and its copy in the other plugin are the same byte for byte; window.test.sh compares them."""
import re
from bisect import bisect_left

LEFT = r"(?<![A-Za-z0-9])"
RIGHT = r"(?![A-Za-z0-9])"
TOPIC_CUT = 120
MARK = "[possible secret withheld: {}]"
INVISIBLE = re.compile(
    "[\x00-\x08\x0e-\x1b\x7f-\x84\x86-\x9f\xad\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff"
    "\ud800-\udfff\U000e0000-\U000e007f]"
)
MARK_START = "[possible secret withheld: "
MARK_PATTERN = re.compile(r"\[possible secret withheld: [a-z ]{1,20}\]")
LINE_BREAK = re.compile("(\r\n|[\n\r\x0b\x0c\x1c\x1d\x1e\x85\u2028\u2029])")
KEY_BEGIN = re.compile(r"-----BEGIN [A-Z ]{0,40}PRIVATE KEY(?: BLOCK)?-----")
KEY_END = re.compile(r"-----END [A-Z ]{0,40}PRIVATE KEY(?: BLOCK)?-----")
ADDRESS_RUN = re.compile(r"[^\s\"`]+")
ADDRESS_USER = re.compile(
    r"(?<=[A-Za-z0-9+.-]://)(?!\[[0-9A-Fa-f:.]{2,64}\])"
    r"(?:(?<!(?i:ssh)://)(?:[^/:']|'(?=\w)){0,256}|(?<=(?i:ssh)://)(?:[^/:@']|'(?=\w)){0,256}):"
)
ADDRESS_PORT = re.compile(r"\d{1,5}(?:[/)\]']|\?[\w.%\[\]-]{1,64}=)")
ADDRESS_HOST = re.compile(r"@(?=[A-Za-z0-9_$%{</?]|\[[0-9A-Fa-f:.]{2,64}\])")
SAME_LENGTH_BREAKS = str.maketrans(dict.fromkeys("\r\x0b\x0c\x1c\x1d\x1e\x85\u2028\u2029", "\n"))
KEY_LINE = re.compile(r"[ \t>|]*(?:[A-Za-z0-9+/=]|\\[nr]){16,}[ \t\r]*")
KEY_LAST_LINE = re.compile(r"[ \t>|]*[A-Za-z0-9+/=]{1,15}[ \t\r]*")
KEY_HEADER = re.compile(r"[ \t>|]*(?:Proc-Type|DEK-Info|Version|Comment|Hash|Charset|MessageID):.*")
KEY_BLANK = re.compile(r"[ \t>|\r]*")
KEY_SAME_LINE = re.compile(r"(?:[A-Za-z0-9+/=]|\\[nr]){16,}")
JWT_RUN = re.compile(
    r"(?<![A-Za-z0-9_-])([A-Za-z0-9_-]{11,})\.eyJ[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]{8,})+"
)
JWT_START = re.compile(LEFT + r"eyJ(?=[A-Za-z0-9_-]{8})")
KINDS = (
    "private key",
    "anthropic key",
    "api key",
    "github token",
    "aws key",
    "slack token",
    "url password",
    "jwt",
)
HYPHENED = (
    ("anthropic key", re.compile(LEFT + r"sk-ant-[A-Za-z0-9_-]{20,}" + RIGHT)),
    ("api key", re.compile(LEFT + r"sk-(?:proj|svcacct|admin)-[A-Za-z0-9_-]{40,}" + RIGHT)),
)
PATTERNS = (
    ("api key", re.compile(LEFT + r"sk-[A-Za-z0-9]{32,}" + RIGHT), 0),
    ("github token", re.compile(LEFT + r"(?:(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82})" + RIGHT), 0),
    ("aws key", re.compile(LEFT + r"(?:AKIA|ASIA)[A-Z0-9]{16}" + RIGHT), 0),
    ("aws key", re.compile(LEFT + r"(?i:(?:aws_?)?secret_?access_?key)[\"']?\s{0,8}[=:]\s{0,8}[\"']?([A-Za-z0-9/+]{40})" + RIGHT), 1),
    ("slack token", re.compile(LEFT + r"xox[abprs]-[A-Za-z0-9-]{10,}" + RIGHT), 0),
)
OPEN_PATTERNS = tuple((kind, re.compile(pattern.pattern.replace(RIGHT, "")), group) for kind, pattern, group in PATTERNS)
TAIL_KINDS = (
    ("sk-ant-", "anthropic key"),
    ("sk-", "api key"),
    ("ghp_", "github token"),
    ("gho_", "github token"),
    ("ghu_", "github token"),
    ("ghs_", "github token"),
    ("ghr_", "github token"),
    ("github_pat_", "github token"),
    ("AKIA", "aws key"),
    ("ASIA", "aws key"),
    ("xox", "slack token"),
    ("eyJ", "jwt"),
    ("-----BEGIN", "private key"),
)
TOPIC_TAIL = re.compile(LEFT + "(" + "|".join(re.escape(start) for start, _ in TAIL_KINDS) + ")")


def find_keys(text):
    begins = list(KEY_BEGIN.finditer(text))
    ends = [match.end() for match in KEY_END.finditer(text)] if begins else []
    found = []
    at = 0
    for index, begin in enumerate(begins):
        if begin.start() < at:
            continue
        following = begins[index + 1].start() if index + 1 < len(begins) else len(text)
        place = bisect_left(ends, begin.end())
        is_closed = place < len(ends) and ends[place] <= following
        stop = ends[place] if is_closed else None
        if not is_closed:
            body = find_body_stop(text[begin.end():following].translate(SAME_LENGTH_BREAKS), 0)
            stop = None if body is None else begin.end() + body
        if stop is not None:
            found.append((begin.start(), stop, "private key"))
            at = stop

    return found


def find_body_stop(text, at):
    same_line = KEY_SAME_LINE.match(text, at)
    stop = same_line.end() if same_line else None
    at = same_line.end() if same_line else at
    rest = KEY_BLANK.match(text, at).end()
    if text[rest:rest + 1] != "\n":
        return stop
    at = rest + 1
    was_body = stop is not None
    while at <= len(text):
        rest = text.find("\n", at)
        rest = len(text) if rest < 0 else rest
        is_body = bool(KEY_LINE.fullmatch(text, at, rest))
        if is_body or (was_body and KEY_LAST_LINE.fullmatch(text, at, rest)):
            stop = rest
        elif not KEY_BLANK.fullmatch(text, at, rest) and (stop is not None or not KEY_HEADER.fullmatch(text, at, rest)):
            return stop
        was_body = is_body
        at = rest + 1

    return stop


def find_jwts(text):
    found = []
    run = JWT_RUN.search(text)
    while run:
        start = JWT_START.search(text, run.start(1), run.end(1))
        if start:
            found.append((start.start(), run.end(), "jwt"))
        run = JWT_RUN.search(text, run.end() if start else run.end(1) + 1)

    return found


def find_address_passwords(text):
    """From the colon of an address to the last @ before a space, a double quote or a backtick, one per run."""
    found = []
    for run in ADDRESS_RUN.finditer(text):
        if "://" not in run.group():
            continue
        hosts = [host.start() for host in ADDRESS_HOST.finditer(text, run.start(), run.end())]
        if not hosts:
            continue
        for user in ADDRESS_USER.finditer(text, run.start(), run.end()):
            if user.end() < hosts[-1] and not ADDRESS_PORT.match(text, user.end(), run.end()):
                found.append((user.end(), hosts[-1], "url password"))
                break

    return found


def get_merged(found):
    merged = []
    for start, end, kind in sorted(found):
        if merged and start < merged[-1][1]:
            last = merged[-1]
            first = min((last[2], kind), key=KINDS.index)
            merged[-1] = (last[0], max(last[1], end), first)
        else:
            merged.append((start, end, kind))

    return merged


def is_random(value):
    return bool(re.search("[0-9]", value) and re.search("[A-Z]", value))


def find_hyphened(text):
    """Keys with hyphens inside; one with no digit or no capital letter is a name, as of a folder."""
    return [
        (match.start(), match.end(), kind)
        for kind, pattern in HYPHENED
        for match in pattern.finditer(text)
        if is_random(match.group())
    ]


def find_secrets(text):
    """The spans (start, end, kind) of possible secrets in text, sorted and merged where they overlap."""
    if not INVISIBLE.search(text):
        return find_in(text)

    return find_joined(text, INVISIBLE.match)


def find_joined(text, is_dropped):
    """The spans of text as it stands and as it reads without the characters is_dropped names, where a value may run into what follows."""
    kept = [at for at, ch in enumerate(text) if not is_dropped(ch)]
    joined = find_in("".join(text[at] for at in kept), OPEN_PATTERNS)

    return get_merged(find_in(text) + [(kept[start], kept[end - 1] + 1, kind) for start, end, kind in joined])


def find_in(text, patterns=None):
    found = find_keys(text) + find_jwts(text) + find_hyphened(text)
    if "://" in text:
        found += find_address_passwords(text)
    for kind, pattern, group in patterns or PATTERNS:
        for match in pattern.finditer(text):
            found.append((match.start(group), match.end(group), kind))

    return get_merged(found)


def get_withheld(
    text,
    spans=None,
    keep_breaks=True,
):
    """text with the value of every span replaced by MARK; keep_breaks leaves the line breaks of a value after it."""
    if spans is None:
        spans = find_secrets(text)
    if not spans:
        return text
    pieces = []
    at = 0
    for start, end, kind in spans:
        pieces.append(text[at:start])
        pieces.append(MARK.format(kind))
        if keep_breaks:
            pieces.extend(LINE_BREAK.findall(text[start:end]))
        at = end
    pieces.append(text[at:])

    return "".join(pieces)


def get_withheld_without(text, is_dropped):
    """text without the characters is_dropped names, its values withheld as they stand and as they join without them."""
    if not any(is_dropped(ch) for ch in text):
        return get_withheld(text, keep_breaks=False)
    withheld = get_withheld(
        text,
        get_merged(find_secrets(text) + find_joined(text, is_dropped)),
        keep_breaks=False,
    )

    return "".join(ch for ch in withheld if not is_dropped(ch))


def get_breaks(text):
    return [match.start() for match in re.finditer("\n", text)]


def get_line_of(breaks, at):
    return bisect_left(breaks, at) + 1


def get_found_lines(text, spans):
    """[(line, kind)] of every span, by the line it starts on, each pair once, in order."""
    breaks = get_breaks(text) if spans else []

    return list(dict.fromkeys((get_line_of(breaks, start), kind) for start, _, kind in spans))


def get_line_kinds(text, spans):
    """{line: kind} for every line that a span touches; the first span on a line names its kind."""
    kinds = {}
    breaks = get_breaks(text) if spans else []
    for start, end, kind in spans:
        first = get_line_of(breaks, start)
        last = get_line_of(breaks, max(start, end - 1))
        for line in range(first, last + 1):
            kinds.setdefault(line, kind)

    return kinds


def get_topic_withheld(topic):
    """A stored topic with its values withheld; one long enough to have been cut loses a start of a pattern at its end."""
    text = get_withheld(topic)
    if len(topic) < TOPIC_CUT:
        return text
    for match in TOPIC_TAIL.finditer(text):
        rest = text[match.start():]
        if match.group() == "-----BEGIN" or not any(ch.isspace() for ch in rest):
            return text[:match.start()] + MARK.format(dict(TAIL_KINDS)[match.group()])

    return text


def get_head_whole(text, head):
    """head, a start of text, without a mark it cuts in two."""
    if MARK_START not in text:
        return head
    for match in MARK_PATTERN.finditer(text):
        if match.start() >= len(head):
            break
        if len(head) < match.end():
            return head[:match.start()]

    return head


def get_tail_whole(text, tail):
    """tail, an end of text, without a mark it cuts in two."""
    if MARK_START not in text:
        return tail
    start = len(text) - len(tail)
    for match in MARK_PATTERN.finditer(text):
        if match.start() < start < match.end():
            return text[match.end():]

    return tail
