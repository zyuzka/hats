"""The note check: citations, number claims, git facts and the state lines.

Part of handoff.py, which holds the contract of the whole hook."""
import os

import handoff_state
from handoff_clock import out_of_time, time_left
from handoff_consts import (
    ALL_VERIFIED,
    CITE,
    CITE_START,
    CLAUSE_BREAK,
    FENCE,
    GIT_FACT,
    INLINE_CODE,
    LINE_LENGTH_LIMIT,
    NOTHING_CHECKED,
    NUMBER_CLAIM,
    PROBLEM_LIMIT,
    RATIO_PERCENT,
    SOURCE_SIZE_LIMIT,
    STATE_FACT_LIMIT,
    SYSTEM_SOURCE,
)
from handoff_files import is_same_file, read_regular, usable
from handoff_paths import cite_in_memory, is_in_notes_folder
from handoff_proc import run
from handoff_text import body_start, bounded_in


def get_hidden(kind):
    return f" — not shown: the line holds a possible secret ({kind})"


def get_said(kind, plain, value):
    return plain + (get_hidden(kind) if kind else value)


def verify_cite(match, base_dir, note_real, cache, kind=None):
    raw = match.group("path").strip().strip("`")
    if not usable(raw):
        return "quote: bad path"
    path = os.path.expanduser(raw)
    if not os.path.isabs(path):
        path = os.path.join(base_dir, path)
    real = os.path.realpath(path)
    if note_real and (real == note_real or is_same_file(real, note_real)):
        return "quote of the note itself is not a source"
    if cite_in_memory(real):
        return get_said(kind, "quote of Claude's memory is not a source", f": {raw}")
    if is_in_notes_folder(real):
        return get_said(kind, "quote of the notes folder is not a source", f": {raw}")
    if real not in cache:
        text = read_regular(real, SOURCE_SIZE_LIMIT)
        cache[real] = None if text is None else text.split("\n")
    lines = cache[real]
    if lines is None:
        return get_said(kind, "quote: no regular file up to 2 MB", f": {raw}")
    number = int(match.group("line"))
    if number < 1 or number > len(lines):
        return f"quote: no such line{get_hidden(kind)}" if kind else f"quote: {raw} has no line {number}"
    key = (real, number)
    if key not in cache:
        cache[key] = " ".join(lines[number - 1].split())
    quoted = next(t for t in (match.group("t1"), match.group("t2"), match.group("t3")) if t is not None)
    want = " ".join(quoted.split())
    if not want:
        return "quote is empty — nothing to compare"
    if not bounded_in(want, cache[key]):
        return get_said(kind, "quote: text not found", f" at {raw}:{number}: \"{want[:60]}\"")
    return None


def check_text(text, base_dir, note_real, kinds=None):
    problems = []
    claims = 0
    cache = {}
    lines = text.split("\n")
    fence = None
    fence_line = 0
    for i in range(body_start(lines), len(lines)):
        number = i + 1
        if out_of_time():
            problems.append((number, "check ran out of time before the end of the note"))
            fence = None
            break
        line = lines[i]
        kind = (kinds or {}).get(number)
        found = FENCE.match(line)
        if fence is None and found:
            fence, fence_line = found.group("fence"), number
            continue
        if fence is not None:
            if found and found.group("fence")[0] == fence[0] and len(found.group("fence")) >= len(fence) \
                    and not found.group("info").strip():
                fence = None
            continue
        if len(line) > LINE_LENGTH_LIMIT:
            problems.append((number, "line longer than 5,000 characters — not checked"))
            continue
        stopped = False
        for match in CITE.finditer(line):
            if out_of_time():
                stopped = True
                break
            claims += 1
            reason = verify_cite(match, base_dir, note_real, cache, kind)
            if reason:
                problems.append((number, reason))
        if stopped:
            problems.append((number, "check ran out of time before the end of the note"))
            break
        rest = CITE.sub(" ", line)
        if CITE_START.search(INLINE_CODE.sub(" ", rest)):
            problems.append((number, "quote not parsed — write (cite: <path>:<line> \"<exact text>\")"))
        for match in RATIO_PERCENT.finditer(rest):
            claims += 1
            n, m = int(match.group("n")), int(match.group("m"))
            p = float(match.group("p").replace(",", "."))
            if m == 0 or abs(n * 100 / m - p) > 1:
                share = "—" if m == 0 else f"{n * 100 / m:.1f}%"
                written = f": {n} of {m} is {share}, written {match.group('p')}%"
                problems.append((number, get_said(kind, "arithmetic", written)))
        for clause in CLAUSE_BREAK.split(SYSTEM_SOURCE.sub("(cmd: -)", RATIO_PERCENT.sub(" ", rest))):
            if not NUMBER_CLAIM.search(clause):
                continue
            claims += 1
            if not SYSTEM_SOURCE.search(clause):
                problems.append((number, "number with no quote and no source"))
                break
    if fence is not None:
        problems.insert(0, (fence_line, "code block not closed — the lines after it were not checked"))
    return problems, claims


def checked_counted(text, base_dir, note_real, kinds=None):
    try:
        return check_text(text, base_dir, note_real, kinds)
    except Exception as error:
        handoff_state.check_errors.append(type(error).__name__)
        if kinds:
            return [(None, f"note check failed ({type(error).__name__})")], 0
        return [(None, f"note check failed ({type(error).__name__}) — check the note yourself")], 0


def get_verdict_line(claims):
    return NOTHING_CHECKED if claims == 0 else ALL_VERIFIED


def problem_lines(problems):
    out = [f"- line {number}: {reason}" if number else f"- {reason}" for number, reason in problems[:PROBLEM_LIMIT]]
    if len(problems) > PROBLEM_LIMIT:
        out.append(f"- and {len(problems) - PROBLEM_LIMIT} more")
    return out


def remote_mark(repo, ref):
    mark = " (local ref, no fetch)"
    if ref.startswith("origin/"):
        return mark
    code, name = run(["git", "-c", "core.fsmonitor=false", "-C", repo, "rev-parse", "--verify", "--quiet",
                      "--symbolic-full-name", "--end-of-options", ref], time_left(1.0))
    if code is None:
        return mark
    return mark if code == 0 and (name or "").startswith("refs/remotes/") else ""


def state_lines(text, kinds=None):
    out = []
    for number, line in enumerate(text.split("\n"), 1):
        match = GIT_FACT.match(line.replace("`", ""))
        if not match:
            continue
        if len(out) >= STATE_FACT_LIMIT:
            out.append("- further state facts not checked: more than four")
            break
        kind = (kinds or {}).get(number)
        out.append(get_state_line(match, kind, number))
    return out


def find_state(raw, ref):
    """(outcome, repo, current, local) of one git fact, the outcome one of STATE_SAID."""
    if not usable(raw):
        return "bad-path", None, None, ""
    repo = os.path.realpath(os.path.expanduser(raw))
    if out_of_time():
        return "late", repo, None, ""
    if not os.path.isdir(repo):
        return "no-folder", repo, None, ""
    code, current = run(["git", "-c", "core.fsmonitor=false", "-C", repo, "rev-parse", "--verify",
                         "--quiet", "--end-of-options", ref + "^{commit}"], time_left(1.0))
    current = (current or "").strip()
    if code is None:
        return "late", repo, None, ""
    if code != 0 or not current:
        return "not-found", repo, None, ""

    return "found", repo, current, remote_mark(repo, ref)


STATE_SAID = {
    "bad-path": "bad path, not checked",
    "late": "no time to check",
    "no-folder": "no such folder",
    "not-found": "not found",
}


def get_state_line(match, kind, number):
    raw, ref, noted = match.group("repo"), match.group("ref"), match.group("sha")
    outcome, repo, current, local = find_state(raw, ref)
    if kind:
        said = STATE_SAID.get(outcome) or ("matches" if current.startswith(noted) else "differs") + local
        return f"- git, line {number}: {said}{get_hidden(kind)}"
    if outcome == "bad-path":
        return f"- git: bad path, {ref} not checked"
    if outcome != "found":
        return f"- git {repo} {ref}: {STATE_SAID[outcome]}"
    if current.startswith(noted):
        return f"- git {repo} {ref} = {noted}: matches{local}"
    return f"- git {repo} {ref}: was {noted}, now {current[:len(noted)]}{local}"
