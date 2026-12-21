"""Possible secrets in a text: where they are, their kind, and the text with their values withheld.

The patterns follow the shape of the gitleaks rules; gitleaks itself is not used. No match means no match
by these patterns, not that the text holds no secret. A kind is the first row of KINDS whose pattern
matched; matches that overlap merge into one, of the kind of the earliest row among them. A private key
runs from its BEGIN line to its END line, or to the end of the text when there is no END. Every other
pattern has a letter or digit boundary on both sides, except the password of an address.

Withholding puts MARK in place of the value and keeps every line break of the value after it, so line
numbers do not move. A cut of a text that holds a mark keeps the mark whole or drops it whole
(get_head_whole, get_tail_whole). A stored topic was cut to its limit before it was checked, so a
literal start of a pattern at its end is withheld up to the end (get_topic_withheld); the password of an
address is not checked by that rule.

This file and its copy in the other plugin are the same byte for byte; window.test.sh compares them."""
import re

LEFT = r"(?<![A-Za-z0-9])"
RIGHT = r"(?![A-Za-z0-9])"
MARK = "[possible secret withheld: {}]"
MARK_START = "[possible secret withheld: "
MARK_PATTERN = re.compile(r"\[possible secret withheld: [a-z ]{1,20}\]")
LINE_BREAK = re.compile("(\r\n|[\n\r\x0b\x0c\x1c\x1d\x1e\x85\u2028\u2029])")
KEY_BEGIN = re.compile(r"-----BEGIN [A-Z ]{0,40}PRIVATE KEY(?: BLOCK)?-----")
KEY_END = re.compile(r"-----END [A-Z ]{0,40}PRIVATE KEY(?: BLOCK)?-----")
URL_PASSWORD = re.compile(
    r"(?i:[a-z][a-z0-9+.-]{0,31})://[^\s/:@]{0,256}:(?!\d{1,5}/)([^\s]{1,256})@"
    r"(?=[A-Za-z0-9.-]+(?:[:/?#\s]|$))(?=[^\s@]{0,2048}(?:\s|$))"
)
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
PATTERNS = (
    ("anthropic key", re.compile(LEFT + r"sk-ant-[A-Za-z0-9_-]{20,400}" + RIGHT), 0),
    ("api key", re.compile(LEFT + r"(?:sk-(?:proj|svcacct|admin)-[A-Za-z0-9_-]{40,400}|sk-[A-Za-z0-9]{32,400})" + RIGHT), 0),
    ("github token", re.compile(LEFT + r"(?:(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82})" + RIGHT), 0),
    ("aws key", re.compile(LEFT + r"(?:AKIA|ASIA)[A-Z0-9]{16}" + RIGHT), 0),
    ("aws key", re.compile(LEFT + r"(?i:aws_secret_access_key)\s{0,8}[=:]\s{0,8}[\"']?([A-Za-z0-9/+]{40})" + RIGHT), 1),
    ("slack token", re.compile(LEFT + r"xox[abprs]-[A-Za-z0-9-]{10,400}" + RIGHT), 0),
    ("url password", URL_PASSWORD, 1),
    ("jwt", re.compile(LEFT + r"eyJ[A-Za-z0-9_-]{8,2000}\.eyJ[A-Za-z0-9_-]{8,2000}\.[A-Za-z0-9_-]{8,2000}" + RIGHT), 0),
)
TOPIC_TAIL = re.compile(LEFT + r"(?:sk-ant-|sk-|gh[pousr]_|github_pat_|AKIA|ASIA|xox|eyJ|-----BEGIN)")
TAIL_KINDS = (
    ("sk-ant-", "anthropic key"),
    ("sk-", "api key"),
    ("gh", "github token"),
    ("github_pat_", "github token"),
    ("AKIA", "aws key"),
    ("ASIA", "aws key"),
    ("xox", "slack token"),
    ("eyJ", "jwt"),
    ("-----BEGIN", "private key"),
)


def find_keys(text):
    found = []
    at = 0
    while True:
        begin = KEY_BEGIN.search(text, at)
        if begin is None:
            return found
        end = KEY_END.search(text, begin.end())
        stop = end.end() if end else len(text)
        found.append((begin.start(), stop, "private key"))
        at = stop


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


def find_secrets(text):
    """The spans (start, end, kind) of possible secrets in text, sorted and merged where they overlap."""
    found = find_keys(text)
    if "://" in text:
        candidates = PATTERNS
    else:
        candidates = [row for row in PATTERNS if row[1] is not URL_PASSWORD]
    for kind, pattern, group in candidates:
        for match in pattern.finditer(text):
            found.append((match.start(group), match.end(group), kind))

    return get_merged(found)


def get_withheld(text, spans=None):
    """text with the value of every span replaced by MARK; the line breaks of a value stay after its mark."""
    if spans is None:
        spans = find_secrets(text)
    if not spans:
        return text
    pieces = []
    at = 0
    for start, end, kind in spans:
        pieces.append(text[at:start])
        pieces.append(MARK.format(kind) + "".join(LINE_BREAK.findall(text[start:end])))
        at = end
    pieces.append(text[at:])

    return "".join(pieces)


def get_line_of(text, at):
    return text.count("\n", 0, at) + 1


def get_found_lines(text, spans):
    """[(line, kind)] of every span, by the line it starts on, each pair once, in order."""
    out = []
    for start, _, kind in spans:
        pair = (get_line_of(text, start), kind)
        if pair not in out:
            out.append(pair)

    return out


def get_line_kinds(text, spans):
    """{line: kind} for every line that a span touches; the first span on a line names its kind."""
    kinds = {}
    for start, end, kind in spans:
        first = get_line_of(text, start)
        last = get_line_of(text, max(start, end - 1))
        for line in range(first, last + 1):
            kinds.setdefault(line, kind)

    return kinds


def get_tail_kind(start):
    return next(kind for prefix, kind in TAIL_KINDS if start.startswith(prefix))


def get_topic_withheld(topic):
    """A stored topic with its values withheld, and a literal start of a pattern at its end withheld to the end."""
    text = get_withheld(topic)
    for match in TOPIC_TAIL.finditer(text):
        rest = text[match.start():]
        if match.group() == "-----BEGIN" or not any(ch.isspace() for ch in rest):
            return text[:match.start()] + MARK.format(get_tail_kind(match.group()))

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
